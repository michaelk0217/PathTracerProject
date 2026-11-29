#pragma once

#include <core/Types.h>

namespace pt
{
// Which direct-lighting integrator runs at the first hit
enum class RestirMode : u32
{
	Off = 0,     // plain Monte Carlo NEE (pathtrace_mc)
	RisOnly = 1, // single-pass RIS, no reuse (restir_di)
	Spatial = 2, // RIS + spatial reuse (initial pass -> spatial pass)
};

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
	RestirMode restirMode = RestirMode::Off;
	u32 spatialNeighbors = 5;     // neighbor reservoirs merged per pixel (Spatial mode)
	float spatialRadius = 30.0f;  // neighbor search radius in pixels (Spatial mode)
	bool restirBiased = false;    // true = plain 1/M weights, false = bias-corrected (Z) weights
};
}