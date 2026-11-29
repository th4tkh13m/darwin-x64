/*
 * Minimal stand-in for Apple's <IOKit/acpi/IOACPIPlatformDevice.h>, which xnu no longer ships.
 *
 * IOPCIFamily's x86 code (ACPI_SUPPORT) only reaches an IOACPIPlatformDevice after a
 * metaCast("IOACPIPlatformDevice") by name succeeds. Without Apple's AppleACPIPlatform no such
 * object exists, so these declarations exist to compile those paths: calls through them are
 * virtual and need no link-time symbol, and nothing here constructs or OSDynamicCasts the class.
 * The constants keep Apple's values.
 */
#ifndef _IOKIT_IOACPIPLATFORMDEVICE_H
#define _IOKIT_IOACPIPLATFORMDEVICE_H

#include <IOKit/IOService.h>
#include <IOKit/IOPlatformExpert.h>

enum {
	kIOACPIMemoryRange    = 0,
	kIOACPIIORange        = 1,
	kIOACPIBusNumberRange = 2
};

#ifndef kACPITablesKey
#define kACPITablesKey "ACPI Tables"
#endif

class IOACPIPlatformDevice : public IOPlatformDevice
{
public:
	virtual IOReturn validateObject(const OSSymbol * objectName) = 0;
	virtual IOReturn validateObject(const char * objectName) = 0;
	virtual IOReturn evaluateObject(const OSSymbol * objectName, OSObject ** result = 0,
	    OSObject * params[] = 0, IOItemCount paramCount = 0, IOOptionBits options = 0) = 0;
	virtual IOReturn evaluateObject(const char * objectName, OSObject ** result = 0,
	    OSObject * params[] = 0, IOItemCount paramCount = 0, IOOptionBits options = 0) = 0;
	virtual IOReturn evaluateInteger(const OSSymbol * objectName, UInt32 * resultInt32,
	    OSObject * params[] = 0, IOItemCount paramCount = 0, IOOptionBits options = 0) = 0;
	virtual IOReturn evaluateInteger(const char * objectName, UInt32 * resultInt32,
	    OSObject * params[] = 0, IOItemCount paramCount = 0, IOOptionBits options = 0) = 0;
};

#endif /* !_IOKIT_IOACPIPLATFORMDEVICE_H */
