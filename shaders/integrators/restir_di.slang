#include "common/direct_lighting.slangh"

// pick one emissive light sample for this hit and test its visibility
float3 estimateEmissiveDirect(Surface s, FrameUniforms frame, inout uint rng, uint candidateCount)
{
    if (frame.lightCount == 0 || candidateCount == 0) return float3(0.0);

    float3 origin = offsetRayOrigin(s.position, s.geometricNormal);
    DirectLightSample selected = {};
    float selectedTarget = 0.0;
    float weightSum = 0.0;

    for (uint i = 0; i < candidateCount; ++i)
    {
        LightSample light = sampleLight(rng, frame.lightCount);
        DirectLightSample candidate = evaluateLightSample(s, origin, light);
        float target = luminance(candidate.rgb);
        if (target <= 0.0) continue;

        float weight = target / light.pdfArea;
        weightSum += weight;
        if (nextRandom(rng) < weight / weightSum)
        {
            selected = candidate;
            selectedTarget = target;
        }
    }

    if (selectedTarget == 0.0) return float3(0.0);
    if (!isVisible(origin, selected.direction, selected.distance * 0.999)) return float3(0.0);

    // every proposal counts here, including the ones with zero weight
    return (selected.rgb / selectedTarget) * (weightSum / float(candidateCount));
}

[shader("raygeneration")]
void rayGen()
{
    uint2 pixel = DispatchRaysIndex().xy;
    uint2 dims = DispatchRaysDimensions().xy;
    FrameUniforms frame = pc.frame[0];
    uint rng = initRng(pixel, dims, frame.frameIndex);

    // send one camera ray through this pixel
    RayDesc ray = primaryRay(frame, pixel, dims, nextRandom2(rng));
    HitPayload hit;
    hit.hitT = -1.0;
    TraceRay(gTlas, RAY_FLAG_NONE, 0xFF, 0, 0, 0, ray, hit);

    float3 color = frame.skyRadiance;
    if (hit.hitT >= 0.0)
    {
        Surface s = evaluateSurface(hit, frame, -ray.Direction);
        if (s.isLight)
            color = hit.frontFace ? s.emission : float3(0.0);
        else
            color = estimateEmissiveDirect(s, frame, rng, frame.reSTIRCandidateCount);
    }

    float3 result = color;
    if (frame.accumulatedFrames > 0)
    {
        float3 prev = gImages[kSlotAccumulation][pixel].rgb;
        result = lerp(prev, color, 1.0 / float(frame.accumulatedFrames + 1));
    }
    gImages[kSlotAccumulation][pixel] = float4(result, 1.0);
}

#include "common/hit_shaders.slangh"
