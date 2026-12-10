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
    Reservoir r = pc.reservoirs[pixel.y * dims.x + pixel.x];

    // this can techniclly be done in a compute shader, but we have the architecture so we do it here
    // I say this because technically, there are no rays being generated in this raygen shader

    float3 color = frame.skyRadiance;
    if (valid)
    {
        if (isLight) {
            color = s.emission;
        } else {
            // https://interplayoflight.wordpress.com/2023/12/17/a-gentler-introduction-to-restir/, look at image describing "Algorithm 3", function shadePixel
            
            //ai assited
            // shade own reservoir start

            //step1
            if (frame.lightCount == 0){
                color = float3(0.0);
            }
            else{
                Reservoir resCombined;
                resCombined.lightIndex = 0;
                resCombined.barys = float2(0.0);
                resCombined.W = 0.0;
                resCombined.M = 0.0;

                float weightSum = 0;
                float selectedTarget = 0.0;

                uint2 usedPixels[64];
                int usedPixelCount = 0;

                //step2
                float3 origin = offsetRayOrigin(s.position, s.geometricNormal);
                LightSample light = lightFromIndex(r.lightIndex, r.barys, frame.lightCount);
                DirectLightSample candidate = evaluateLightSample(s, origin, light);
                float target = luminance(candidate.rgb);

                float mergeWeight = target * r.W * r.M;
                weightSum += mergeWeight;
                resCombined.M += r.M;

                if(mergeWeight > 0 && (nextRandom(rng) < mergeWeight / weightSum)){
                    resCombined.lightIndex = r.lightIndex;
                    resCombined.barys = r.barys;
                    selectedTarget = target;
                }
                usedPixels[usedPixelCount] = pixel;
                usedPixelCount++;

                //step3
                for (int i = 0; i < frame.spatialNeighbors; i++){
                    float randRadius = sqrt(nextRandom(rng)) * frame.spatialRadius;
                    float randAngle = nextRandom(rng)*2.0 * kPi;
                    float horizontalOffset = cos(randAngle) * randRadius;
                    float verticalOffset = sin(randAngle) * randRadius;
                    int2 neighbor = int2(pixel) + int2(round(float2(horizontalOffset, verticalOffset)));

                    if(neighbor.x < 0 || neighbor.y < 0 || neighbor.x >= int(dims.x) || neighbor.y >= int(dims.y)){
                        continue;
                    }
                    if(all(neighbor == int2(pixel))){
                        continue;
                    }
                    bool neighValid;
                    bool neighIsLight;
                    Surface neighSurface = loadFromGBuffer(uint2 (neighbor), frame, neighValid, neighIsLight);

                    if(!neighValid || neighIsLight){
                        continue;
                    }
                    if(dot(s.normal, neighSurface.normal) < .9){
                        continue;
                    }

        
                    if(abs(length(s.position - frame.cameraPosition) - length(neighSurface.position - frame.cameraPosition)) > (.1 * length(s.position - frame.cameraPosition))){
                        continue;
                    }


                    Reservoir neighReservoir = pc.reservoirs[neighbor.y * dims.x + neighbor.x];

                    if (neighReservoir.M == 0) {
                        continue;
                    }
                    LightSample neighLight = lightFromIndex(neighReservoir.lightIndex, neighReservoir.barys, frame.lightCount);
                    DirectLightSample neighborCandidate = evaluateLightSample(s, origin, neighLight);
                    float neighborTarget = luminance(neighborCandidate.rgb);
                    mergeWeight = neighborTarget * neighReservoir.W * neighReservoir.M;
                    weightSum += mergeWeight;
                    resCombined.M += neighReservoir.M;

                    if(mergeWeight > 0 && (nextRandom(rng) < mergeWeight / weightSum)) {
                        resCombined.lightIndex = neighReservoir.lightIndex;
                        resCombined.barys = neighReservoir.barys;
                        selectedTarget = neighborTarget;
                    }
                    usedPixels[usedPixelCount] = neighbor;
                    usedPixelCount++;
                }

                // step4
                if(selectedTarget == 0.0) {
                    resCombined.W = 0.0;
                } else {
                    float Z = 0.0;
                    
                    for(int i = 0; i < usedPixelCount; i++){
                        bool usedPixelValid, usedPixelIsLight;
                        
                        Surface usedPixelSurface = loadFromGBuffer(usedPixels[i], frame, usedPixelValid, usedPixelIsLight);
                        float3 usedPixelOrigin = offsetRayOrigin(usedPixelSurface.position, usedPixelSurface.geometricNormal);
                        if(luminance(evaluateLightSample(usedPixelSurface, usedPixelOrigin, lightFromIndex(resCombined.lightIndex, resCombined.barys, frame.lightCount)).rgb) > 0.0){
                            Z += pc.reservoirs[usedPixels[i].y * dims.x + usedPixels[i].x].M;
                        }
                    }
                    resCombined.W = (Z > 0.0) ? weightSum / (Z * selectedTarget) : 0.0;
                }
                
                //step5
                LightSample finalLight = lightFromIndex(resCombined.lightIndex, resCombined.barys, frame.lightCount);
                DirectLightSample finalCandidate = evaluateLightSample(s, origin, finalLight);
                if ((luminance(finalCandidate.rgb) == 0.0) || (!isVisible(origin, finalCandidate.direction, finalCandidate.distance * 0.999))) {
                    color = float3(0.0);
                } else {
                    color = finalCandidate.rgb * resCombined.W;
                }
            }

            // shade own reservoir end
        }
    }

    // accumulate start
    float3 result = color;
    if (frame.accumulatedFrames > 0)
    {
        float3 prev = gImages[kSlotAccumulation][pixel].rgb;
        result = lerp(prev, color, 1.0 / float(frame.accumulatedFrames + 1));
    }
    gImages[kSlotAccumulation][pixel] = float4(result, 1.0);
    // accumulate end
}

#include "common/hit_shaders.slangh"