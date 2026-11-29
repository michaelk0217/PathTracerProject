#include "common/restir.slangh"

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
