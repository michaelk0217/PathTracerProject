#include "common/restir.slangh"

Surface loadFromGBuffer(uint2 pixel, FrameUniforms frame, out bool valid, out bool isLight) {
    float4 gPosHit = gImages[kSlotGBufferPositionHit][pixel];
    float4 gNorm = gImages[kSlotGBufferNormal][pixel];
    float4 gColorM = gImages[kSlotGBufferColorM][pixel];
    float4 gEmR = gImages[kSlotGBufferEmissionR][pixel];

    Surface s;
    s.position = gPosHit.xyz;
    s.normal = octDecode(gNorm.xy);
    s.geometricNormal = octDecode(gNorm.zw);
    s.wo = normalize(frame.cameraPosition - s.position); // wo is just the incoming direction
    s.bsdf.baseColor = gColorM.rgb;
    s.bsdf.metallic = gColorM.w;
    s.bsdf.roughness = gEmR.w;
    s.albedo = gColorM.rgb;
    s.emission = gEmR.rgb;

    // ai assisted
    isLight = any(gEmR.rgb > 0.0);
    // ai: careful: today isLight comes from the material, so a back-faced light has isLight = true
    // but contributes 0. Store an explicit flag bit if you need that exact behavior.
    s.isLight = isLight;

    valid = (gPosHit.w >= 0.0);
    return s;
}

[shader("raygeneration")]
void rayGen()
{
    uint2 pixel = DispatchRaysIndex().xy;
    uint2 dims = DispatchRaysDimensions().xy;
    FrameUniforms frame = pc.frame[0];
    uint rng = initRng(pixel, dims, frame.frameIndex);

    bool valid, isLight;
    Surface s = loadFromGBuffer(pixel, frame, valid, isLight);

    // this can techniclly be done in a compute shader, but we have the architecture so we do it here
    // I say this because technically, there are no rays being generated in this raygen shader

    float3 color = frame.skyRadiance;
    if (valid)
    {
        color = isLight ? s.emission : estimateEmissiveDirect(s, frame, rng, frame.reSTIRCandidateCount);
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
