/*
 * SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 The kido authors
 *
 * kido-metal-smoke: a Metal compute round trip through kido's Metal.framework and the host GPU.
 * Compiles a kernel from MSL source, runs it over a buffer, and checks every element. Plain C on the
 * Objective-C runtime, so it builds without Metal headers. Exit status 0 when the GPU computed the
 * right answer.
 */
#include <objc/message.h>
#include <objc/runtime.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

typedef void *obj_t;
typedef struct { unsigned long width, height, depth; } MTLSize;

extern obj_t MTLCreateSystemDefaultDevice(void);

#define SEL_(s) sel_registerName(s)
#define MSG(ret, ...) ((ret (*)(obj_t, SEL, ##__VA_ARGS__))objc_msgSend)

static obj_t nsstring(const char *s)
{
	return MSG(obj_t, const char *)((obj_t)objc_getClass("NSString"), SEL_("stringWithUTF8String:"), s);
}

static const char *cstring(obj_t s)
{
	return s ? MSG(const char *)(s, SEL_("UTF8String")) : "(null)";
}

static const char *describe(obj_t err)
{
	return err ? cstring(MSG(obj_t)(err, SEL_("localizedDescription"))) : "unknown error";
}

static int run_metallib(obj_t dev, const char *path)
{
	enum { N = 4096 };
	obj_t err = NULL;
	obj_t url = MSG(obj_t, obj_t)((obj_t)objc_getClass("NSURL"), SEL_("fileURLWithPath:"), nsstring(path));
	obj_t lib = url ? MSG(obj_t, obj_t, obj_t *)(dev, SEL_("newLibraryWithURL:error:"), url, &err) : NULL;
	if (!lib) {
		fprintf(stderr, "kido-metal-smoke: metallib load (%s): %s\n", path, describe(err));
		return 1;
	}
	obj_t fn = MSG(obj_t, obj_t)(lib, SEL_("newFunctionWithName:"), nsstring("vec_add"));
	obj_t pso = fn ? MSG(obj_t, obj_t, obj_t *)(dev, SEL_("newComputePipelineStateWithFunction:error:"), fn, &err) : NULL;
	if (!pso) {
		fprintf(stderr, "kido-metal-smoke: metallib pipeline: %s\n", describe(err));
		return 1;
	}
	obj_t ba = MSG(obj_t, unsigned long, unsigned long)(dev, SEL_("newBufferWithLength:options:"), N * sizeof(float), 0);
	obj_t bb = MSG(obj_t, unsigned long, unsigned long)(dev, SEL_("newBufferWithLength:options:"), N * sizeof(float), 0);
	obj_t bo = MSG(obj_t, unsigned long, unsigned long)(dev, SEL_("newBufferWithLength:options:"), N * sizeof(float), 0);
	obj_t bn = MSG(obj_t, unsigned long, unsigned long)(dev, SEL_("newBufferWithLength:options:"), sizeof(uint32_t), 0);
	float *a = ba ? MSG(float *)(ba, SEL_("contents")) : NULL;
	float *b = bb ? MSG(float *)(bb, SEL_("contents")) : NULL;
	float *o = bo ? MSG(float *)(bo, SEL_("contents")) : NULL;
	uint32_t *np = bn ? MSG(uint32_t *)(bn, SEL_("contents")) : NULL;
	if (!a || !b || !o || !np) {
		fprintf(stderr, "kido-metal-smoke: no buffer\n");
		return 1;
	}
	for (int i = 0; i < N; i++) {
		a[i] = (float)i * 1.25f - 50.0f;
		b[i] = (float)i * -0.5f + 17.5f;
		o[i] = 0.0f;
	}
	*np = (uint32_t)N;

	obj_t q = MSG(obj_t)(dev, SEL_("newCommandQueue"));
	obj_t cb = MSG(obj_t)(q, SEL_("commandBuffer"));
	obj_t enc = MSG(obj_t)(cb, SEL_("computeCommandEncoder"));
	MSG(void, obj_t)(enc, SEL_("setComputePipelineState:"), pso);
	MSG(void, obj_t, unsigned long, unsigned long)(enc, SEL_("setBuffer:offset:atIndex:"), ba, 0, 0);
	MSG(void, obj_t, unsigned long, unsigned long)(enc, SEL_("setBuffer:offset:atIndex:"), bb, 0, 1);
	MSG(void, obj_t, unsigned long, unsigned long)(enc, SEL_("setBuffer:offset:atIndex:"), bo, 0, 2);
	MSG(void, obj_t, unsigned long, unsigned long)(enc, SEL_("setBuffer:offset:atIndex:"), bn, 0, 3);
	MTLSize grid = { N, 1, 1 }, group = { 64, 1, 1 };
	MSG(void, MTLSize, MTLSize)(enc, SEL_("dispatchThreads:threadsPerThreadgroup:"), grid, group);
	MSG(void)(enc, SEL_("endEncoding"));
	MSG(void)(cb, SEL_("commit"));
	MSG(void)(cb, SEL_("waitUntilCompleted"));
	long status = MSG(long)(cb, SEL_("status"));
	if (status != 4 /* MTLCommandBufferStatusCompleted */) {
		fprintf(stderr, "kido-metal-smoke: metallib command buffer status %ld: %s\n", status,
		    describe(MSG(obj_t)(cb, SEL_("error"))));
		return 1;
	}
	for (int i = 0; i < N; i++) {
		float want = a[i] + b[i];
		if (o[i] != want) {
			fprintf(stderr, "kido-metal-smoke: out[%d] = %f, want %f\n", i, o[i], want);
			return 1;
		}
	}
	printf("ok: %d elements computed on the GPU via precompiled metallib (%s)\n", N, path);
	return 0;
}

int main(int argc, char **argv)
{
	enum { N = 4096 };
	static const char *src =
	    "#include <metal_stdlib>\n"
	    "using namespace metal;\n"
	    "kernel void kido_smoke(device float *a [[buffer(0)]],\n"
	    "                       uint i [[thread_position_in_grid]]) {\n"
	    "    a[i] = a[i] * 2.0f + 1.0f;\n"
	    "}\n";
	obj_t err = NULL;

	obj_t dev = MTLCreateSystemDefaultDevice();
	if (!dev) {
		fprintf(stderr, "kido-metal-smoke: no Metal device (run the container with --gpu)\n");
		return 1;
	}
	printf("device: %s\n", cstring(MSG(obj_t)(dev, SEL_("name"))));

	if (argc >= 3 && strcmp(argv[1], "--metallib") == 0)
		return run_metallib(dev, argv[2]);

	obj_t lib = MSG(obj_t, obj_t, obj_t, obj_t *)(dev, SEL_("newLibraryWithSource:options:error:"), nsstring(src), NULL, &err);
	if (!lib) {
		fprintf(stderr, "kido-metal-smoke: compile: %s\n", describe(err));
		return 1;
	}
	obj_t fn = MSG(obj_t, obj_t)(lib, SEL_("newFunctionWithName:"), nsstring("kido_smoke"));
	obj_t pso = fn ? MSG(obj_t, obj_t, obj_t *)(dev, SEL_("newComputePipelineStateWithFunction:error:"), fn, &err) : NULL;
	if (!pso) {
		fprintf(stderr, "kido-metal-smoke: pipeline: %s\n", describe(err));
		return 1;
	}
	obj_t buf = MSG(obj_t, unsigned long, unsigned long)(dev, SEL_("newBufferWithLength:options:"), N * sizeof(float), 0);
	float *p = buf ? MSG(float *)(buf, SEL_("contents")) : NULL;
	if (!p) {
		fprintf(stderr, "kido-metal-smoke: no buffer\n");
		return 1;
	}
	for (int i = 0; i < N; i++)
		p[i] = (float)i;

	obj_t q = MSG(obj_t)(dev, SEL_("newCommandQueue"));
	obj_t cb = MSG(obj_t)(q, SEL_("commandBuffer"));
	obj_t enc = MSG(obj_t)(cb, SEL_("computeCommandEncoder"));
	MSG(void, obj_t)(enc, SEL_("setComputePipelineState:"), pso);
	MSG(void, obj_t, unsigned long, unsigned long)(enc, SEL_("setBuffer:offset:atIndex:"), buf, 0, 0);
	MTLSize grid = { N, 1, 1 }, group = { 64, 1, 1 };
	MSG(void, MTLSize, MTLSize)(enc, SEL_("dispatchThreads:threadsPerThreadgroup:"), grid, group);
	MSG(void)(enc, SEL_("endEncoding"));
	MSG(void)(cb, SEL_("commit"));
	MSG(void)(cb, SEL_("waitUntilCompleted"));
	long status = MSG(long)(cb, SEL_("status"));
	if (status != 4 /* MTLCommandBufferStatusCompleted */) {
		fprintf(stderr, "kido-metal-smoke: command buffer status %ld: %s\n", status,
		    describe(MSG(obj_t)(cb, SEL_("error"))));
		return 1;
	}
	for (int i = 0; i < N; i++) {
		if (p[i] != (float)i * 2.0f + 1.0f) {
			fprintf(stderr, "kido-metal-smoke: a[%d] = %f, want %f\n", i, p[i], (float)i * 2.0f + 1.0f);
			return 1;
		}
	}
	printf("ok: %d elements computed on the GPU\n", N);
	return 0;
}
