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

int main(void)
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
