/*
 * PDX86PlatformExpert: the x86_64 platform driver for KidoDarwin under KVM (QEMU q35 + OVMF).
 *
 * On a Mac, Apple's closed AppleACPIPlatform matches the "ACPI" root device and provides
 * everything here; without a platform driver xnu panics with "Unable to find driver for this
 * platform: ACPI". This one does the minimum a virtual machine needs:
 *
 *  - Interrupts. xnu hands every device vector to the single handler installed with
 *    ml_install_interrupt_handler. Devices use MSI/MSI-X, whose vectors IOPCIFamily's
 *    IOPCIMessagedInterruptController owns (0x70..0x1ff); the handler forwards those to it and
 *    sends the local APIC its EOI. There is no IOAPIC driver, so no legacy INTx.
 *  - Processors. xnu-loader lists the enabled local APICs from ACPI's MADT under /cpus. Each
 *    becomes a PDX86CPU, registered with ml_processor_register, then started in CPU number
 *    order; xnu itself sends the INIT/SIPI.
 *  - The calendar, from the CMOS RTC (QEMU keeps it on the host's UTC clock), or kido_time.
 *  - Halt and restart through q35's ACPI PM1a control and reset control registers.
 *
 * The PCI host bridge is the loader's /pci node (pci-host-ecam-generic from ACPI's MCFG), which
 * IODTPlatformExpert publishes as a nub for PDEcamPCI.
 */

#include <IOKit/IOPlatformExpert.h>
#include <IOKit/IODeviceTreeSupport.h>
#include <IOKit/IOInterruptController.h>
#include <IOKit/IOCPU.h>
#include <IOKit/IOLib.h>
#include <kern/clock.h>

extern "C" {
void lapic_end_of_interrupt(void);
void ml_set_max_cpus(unsigned int max_cpus);
uint32_t ml_get_apicid(uint32_t cpu);
kern_return_t ml_processor_register(cpu_id_t cpu_id, uint32_t lapic_id, processor_t *processor_out,
    boolean_t boot_cpu, boolean_t start);
void ml_install_interrupt_handler(void *nub, int source, void *target, IOInterruptHandler handler,
    void *refCon);
}

#define PD_LOG(fmt, ...) IOLog("PDX86PlatformExpert: " fmt, ##__VA_ARGS__)

// IOPCIFamily's x86 messaged-interrupt vectors (IOPCIBridge.cpp kBaseMessagedInterruptVectors)
#define PD_MSI_VECTOR_FIRST 0x70
#define PD_MSI_VECTOR_END   0x200
#define PD_MAX_CPUS         64

static inline void outb(uint16_t port, uint8_t v) { __asm__ volatile ("outb %0, %1" : : "a"(v), "Nd"(port)); }
static inline void outw(uint16_t port, uint16_t v) { __asm__ volatile ("outw %0, %1" : : "a"(v), "Nd"(port)); }
static inline uint8_t inb(uint16_t port) { uint8_t v; __asm__ volatile ("inb %1, %0" : "=a"(v) : "Nd"(port)); return v; }

class PDX86CPU : public IOCPU
{
	OSDeclareDefaultStructors(PDX86CPU);

public:
	uint32_t lapicID;

	void setNumber(UInt32 n) { setCPUNumber(n); }

	void initCPU(bool boot) APPLE_KEXT_OVERRIDE { setCPUState(kIOCPUStateRunning); }
	void quiesceCPU(void) APPLE_KEXT_OVERRIDE {}
	// xnu starts x86 processors itself (cpu_topology_start_cpu -> processor_boot -> INIT/SIPI)
	kern_return_t startCPU(vm_offset_t, vm_offset_t) APPLE_KEXT_OVERRIDE { return KERN_SUCCESS; }
	void haltCPU(void) APPLE_KEXT_OVERRIDE {}
	const OSSymbol *getCPUName(void) APPLE_KEXT_OVERRIDE
	{
		return OSSymbol::withCStringNoCopy(getCPUNumber() == 0 ? "Primary0" : "Secondary");
	}
};

OSDefineMetaClassAndStructors(PDX86CPU, IOCPU);

class PDX86PlatformExpert : public IODTPlatformExpert
{
	OSDeclareDefaultStructors(PDX86PlatformExpert);

	IOInterruptController *fMSI;
	uint32_t fBootLapic;
	long fBootSecs;     // kido_time, when the RTC reads nothing sane
	uint64_t fBootNs;

	static void handleVector(void *target, void *refCon, void *nub, int vector);
	bool startCPUs(void);

public:
	IOService *probe(IOService *provider, SInt32 *score) APPLE_KEXT_OVERRIDE;
	bool start(IOService *provider) APPLE_KEXT_OVERRIDE;
	IOReturn registerInterruptController(OSSymbol *name, IOInterruptController *ic) APPLE_KEXT_OVERRIDE;
	IOReturn callPlatformFunction(const OSSymbol *functionName, bool waitForFunction,
	    void *param1, void *param2, void *param3, void *param4) APPLE_KEXT_OVERRIDE;
	int haltRestart(unsigned int type) APPLE_KEXT_OVERRIDE;
	long getGMTTimeOfDay(void) APPLE_KEXT_OVERRIDE;
	void setGMTTimeOfDay(long secs) APPLE_KEXT_OVERRIDE;
	bool getMachineName(char *name, int maxLength) APPLE_KEXT_OVERRIDE;
	bool getModelName(char *name, int maxLength) APPLE_KEXT_OVERRIDE;
	const char *deleteList(void) APPLE_KEXT_OVERRIDE { return "('pd-delete-none')"; }
	// only devices get nubs: /pci for PDEcamPCI; the processors are PDX86CPUs made here
	const char *excludeList(void) APPLE_KEXT_OVERRIDE
	{
		return "('chosen', 'memory', 'options', 'product', 'efi', 'cpus', 'packages')";
	}
};

#define super IODTPlatformExpert
OSDefineMetaClassAndStructors(PDX86PlatformExpert, IODTPlatformExpert);

IOService *
PDX86PlatformExpert::probe(IOService *provider, SInt32 *score)
{
	IOService *result = super::probe(provider, score);
	if (result && score)
		*score = 10000;
	return result;
}

bool
PDX86PlatformExpert::start(IOService *provider)
{
	if (!super::start(provider))
		return false;

	// before any device can raise one; vectors outside the MSI range just get their EOI
	ml_install_interrupt_handler(this, 0, this, &PDX86PlatformExpert::handleVector, NULL);

	if (!startCPUs())
		return false;

	if (!PE_parse_boot_argn("kido_time", &fBootSecs, sizeof(fBootSecs)))
		fBootSecs = 0;
	absolutetime_to_nanoseconds(mach_absolute_time(), &fBootNs);
	// the calendar is ready now, so IOKitInitializeTime does not wait 30 s for an IORTC
	publishResource("IORTC", this);

	registerService();
	PD_LOG("started, calendar %ld\n", getGMTTimeOfDay());
	return true;
}

// The processors from the loader's /cpus (MADT order, boot processor first); one when it has none
bool
PDX86PlatformExpert::startCPUs(void)
{
	uint32_t lapic[PD_MAX_CPUS];
	unsigned int n = 0;
	uint32_t bootLapic = ml_get_apicid(0);
	fBootLapic = bootLapic;

	IORegistryEntry *cpus = IORegistryEntry::fromPath("/cpus", gIODTPlane);
	OSIterator *it = cpus ? cpus->getChildIterator(gIODTPlane) : NULL;
	IORegistryEntry *child;
	while (it && n < PD_MAX_CPUS && (child = (IORegistryEntry *)it->getNextObject()) != NULL) {
		OSData *reg = OSDynamicCast(OSData, child->getProperty("reg"));
		if (reg && reg->getLength() >= sizeof(uint32_t))
			lapic[n++] = *(const uint32_t *)reg->getBytesNoCopy();
	}
	OSSafeReleaseNULL(it);
	OSSafeReleaseNULL(cpus);
	if (n == 0)
		lapic[n++] = bootLapic;

	// xnu numbers processors by APIC id (cpu_topology_sort) and wants them started in that order
	for (unsigned int i = 1; i < n; i++)
		for (unsigned int j = i; j > 0 && lapic[j - 1] > lapic[j]; j--) {
			uint32_t t = lapic[j]; lapic[j] = lapic[j - 1]; lapic[j - 1] = t;
		}

	ml_set_max_cpus(n);

	PDX86CPU *cpu[PD_MAX_CPUS];
	processor_t proc;
	for (unsigned int i = 0; i < n; i++) {
		cpu[i] = new PDX86CPU;
		if (!cpu[i] || !cpu[i]->init())
			return false;
		cpu[i]->lapicID = lapic[i];
		cpu[i]->setNumber(i);
		// attach(0) would make a cpu the IOService root and unbalance the root busy count
		cpu[i]->attach(this);
		if (ml_processor_register((cpu_id_t)cpu[i], lapic[i], &proc, lapic[i] == bootLapic, FALSE) != KERN_SUCCESS) {
			PD_LOG("ml_processor_register(apic %u) failed\n", lapic[i]);
			return false;
		}
	}
	for (unsigned int i = 0; i < n; i++) {
		if (ml_processor_register((cpu_id_t)cpu[i], lapic[i], &proc, lapic[i] == bootLapic, TRUE) != KERN_SUCCESS)
			PD_LOG("cpu %u (apic %u) did not start\n", i, lapic[i]);
		if (lapic[i] == bootLapic)
			cpu[i]->initCPU(true);
		cpu[i]->registerService();
	}
	PD_LOG("%u processor(s), boot apic %u\n", n, bootLapic);
	return true;
}

IOReturn
PDX86PlatformExpert::registerInterruptController(OSSymbol *name, IOInterruptController *ic)
{
	IOReturn ret = super::registerInterruptController(name, ic);
	if (ret == kIOReturnSuccess && ic && !strcmp(ic->getMetaClass()->getClassName(), "IOPCIMessagedInterruptController")) {
		fMSI = ic;
		PD_LOG("MSI vectors 0x%x-0x%x go to %s\n", PD_MSI_VECTOR_FIRST, PD_MSI_VECTOR_END - 1, name->getCStringNoCopy());
	}
	return ret;
}

// IOPCIFamily asks for the MSI message of each vector it allocates (AppleACPIPlatform answers on a
// Mac): the local APIC's message window, physical destination the boot processor, fixed delivery,
// edge triggered. message[0..1] is the address, message[2] the data.
IOReturn
PDX86PlatformExpert::callPlatformFunction(const OSSymbol *functionName, bool waitForFunction,
    void *param1, void *param2, void *param3, void *param4)
{
	if (functionName && functionName->isEqualTo("GetMessagedInterruptAddress") && param4) {
		uint32_t vector = (uint32_t)(uintptr_t)param3;
		uint32_t *message = (uint32_t *)param4;

		message[0] = 0xfee00000 | ((fBootLapic & 0xff) << 12);
		message[1] = 0;
		message[2] = vector & 0xff;
		return kIOReturnSuccess;
	}
	return super::callPlatformFunction(functionName, waitForFunction, param1, param2, param3, param4);
}

void
PDX86PlatformExpert::handleVector(void *target, void *, void *, int vector)
{
	PDX86PlatformExpert *me = (PDX86PlatformExpert *)target;
	IOInterruptController *msi = me->fMSI;

	if (msi && vector >= PD_MSI_VECTOR_FIRST && vector < PD_MSI_VECTOR_END)
		msi->handleInterrupt(NULL, NULL, vector);
	lapic_end_of_interrupt();
}

int
PDX86PlatformExpert::haltRestart(unsigned int type)
{
	switch (type) {
	case kPEHaltCPU:
		// ACPI S5: SLP_EN with q35's \_S5 SLP_TYP 0, at the ICH9 PM1a control (PMBASE 0x600) and,
		// should that do nothing, PIIX4's (0xb000)
		outw(0x604, 1 << 13);
		outw(0xb004, 1 << 13);
		break;
	case kPERestartCPU:
	case kPEPanicRestartCPU:
	case kPEUPSDelayHaltCPU:
		// reset control register: full reset; QEMU's -no-reboot turns it into an exit
		outb(0xcf9, 0x02);
		outb(0xcf9, 0x06);
		// the keyboard controller's pulse, for chipsets without 0xcf9
		outb(0x64, 0xfe);
		break;
	default:
		return super::haltRestart(type);
	}
	for (;;)
		__asm__ volatile ("cli; hlt");
	return 0;
}

static unsigned int
cmos(uint8_t reg)
{
	outb(0x70, reg);
	return inb(0x71);
}

static unsigned int
bcd(unsigned int v, bool binary)
{
	return binary ? v : (v & 0x0f) + (v >> 4) * 10;
}

static long
days_from_civil(long y, unsigned int m, unsigned int d)
{
	y -= m <= 2;
	long era = (y >= 0 ? y : y - 399) / 400;
	unsigned long yoe = (unsigned long)(y - era * 400);
	unsigned long doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1;
	unsigned long doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
	return era * 146097 + (long)doe - 719468;
}

long
PDX86PlatformExpert::getGMTTimeOfDay(void)
{
	unsigned int sec, min, hour, day, mon, year, cent, b;

	// read twice until stable, never during an update
	for (int tries = 0; tries < 1000; tries++) {
		while (cmos(0x0a) & 0x80) {}
		sec = cmos(0x00); min = cmos(0x02); hour = cmos(0x04);
		day = cmos(0x07); mon = cmos(0x08); year = cmos(0x09); cent = cmos(0x32);
		if (sec == cmos(0x00))
			break;
	}
	b = cmos(0x0b);
	bool binary = b & 0x04;
	bool h12 = !(b & 0x02);
	bool pm = hour & 0x80;
	hour = bcd(hour & 0x7f, binary);
	if (h12)
		hour = (hour % 12) + (pm ? 12 : 0);
	long y = (long)bcd(year, binary) + (cent ? (long)bcd(cent, binary) * 100 : 2000);
	mon = bcd(mon, binary);
	day = bcd(day, binary);

	if (y >= 2020 && mon >= 1 && mon <= 12 && day >= 1 && day <= 31)
		return days_from_civil(y, mon, day) * 86400 + hour * 3600 + bcd(min, binary) * 60 + bcd(sec, binary);

	// no usable RTC: kido_time, counted on from uptime
	if (fBootSecs > 0) {
		uint64_t ns;
		absolutetime_to_nanoseconds(mach_absolute_time(), &ns);
		return fBootSecs + (long)((ns - fBootNs) / NSEC_PER_SEC);
	}
	return 0;
}

void
PDX86PlatformExpert::setGMTTimeOfDay(long secs)
{
	// the RTC follows the host clock; keep only the fallback in step
	uint64_t ns;
	absolutetime_to_nanoseconds(mach_absolute_time(), &ns);
	fBootSecs = secs - (long)((ns - fBootNs) / NSEC_PER_SEC);
}

bool
PDX86PlatformExpert::getMachineName(char *name, int maxLength)
{
	strlcpy(name, "x86_64", maxLength);
	return true;
}

bool
PDX86PlatformExpert::getModelName(char *name, int maxLength)
{
	strlcpy(name, "KidoDarwin,1", maxLength);
	return true;
}
