#include "common/bindings.slangh"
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

    if (hit.hitT >= 0.0)
    {
        Surface s = evaluateSurface(hit, frame, -ray.Direction);

        // write to the 4 images necessary for gbuffer loading
        gImages[kSlotGBufferPositionHit][pixel] = float4(s.position.xyz, hit.hitT);
        gImages[kSlotGBufferNormal][pixel] = float4(octEncode(s.normal.xyz), octEncode(s.geometricNormal.xyz));
        gImages[kSlotGBufferColorM][pixel] = float4(s.albedo, s.bsdf.metallic);
        gImages[kSlotGBufferEmissionR][pixel] = float4(s.emission, s.bsdf.roughness);

        if (s.isLight) {
            pc.reservoirs[pixel.y * dims.x + pixel.x].M = 0.0;
            pc.reservoirs[pixel.y * dims.x + pixel.x].W = 0.0;
        } else {
            buildReservoir(pc.reservoirs[pixel.y * dims.x + pixel.x], s, frame, rng, frame.reSTIRCandidateCount);
        }
    } else {
        pc.reservoirs[pixel.y * dims.x + pixel.x].M = 0.0;
        pc.reservoirs[pixel.y * dims.x + pixel.x].W = 0.0;
        gImages[kSlotGBufferPositionHit][pixel] = float4(float3(0.0), -1.0); // just to make sure that a miss doesn't leave the hitT as 0.0, which is technically a valid surface... AI caught this
    }
}

[shader("miss")]
void miss(inout HitPayload p)
{
    p.hitT = -1.0;
}

[shader("closesthit")]
void closestHit(inout HitPayload p, in BuiltInTriangleIntersectionAttributes attr)
{
    SurfaceHit s = fetchSurface(InstanceID(), PrimitiveIndex(), attr.barycentrics, ObjectToWorld3x4(),
                                WorldRayOrigin(), WorldRayDirection(), RayTCurrent());
    p.hitT = RayTCurrent();
    p.position = s.position;
    p.normal = s.normal;
    p.geometricNormal = s.geometricNormal;
    p.uv = s.uv;
    p.materialIndex = s.materialIndex;
    p.tangent = s.tangent;
    p.bitangent = s.bitangent;
    p.frontFace = s.frontFace;
}

// technically not used, but just thrown in because pipeline creation requires
[shader("miss")]
void shadowMiss(inout ShadowPayload p)
{
    p.hit = false;
}