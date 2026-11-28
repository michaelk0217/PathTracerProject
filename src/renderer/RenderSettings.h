#pragma once

#include <core/Types.h>

namespace pt
{
// Data edited by UI and read by renderer
struct RenderSettings
{
	u32 maxBounces = 8;
	u32 lightSampleCount = 16;
	u32 reSTIRCandidateCount = 16;
	float exposure = 1.0f;
	u32 debugView = 0;
	u32 tonemapper = 1;
	bool vsync = true;
	bool accumulate = true;
	// ai generated
	u32 targetFrames = 0; // 0 = no limit; N = stop after N frames
	// added with ai
	bool restir = false; // ReSTIR DI for bounce-0 emissive direct lighting (off = plain NEE)
};
}