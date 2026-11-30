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
                resCombined.W = 0;
                resCombined.M = 0;

                float weightSum = 0;
                float selectedTarget = 0.0;

                uint2 usedPixels[64];
                int usedPixelCount = 0;
                //step2
                float3 origin = offsetRayOrigin(s.position, s.geometricNormal);
                LightSample light = lightFromIndex(r.lightIndex, r.barys, frame.lightCount);
                DirectLightSample candidate = evaluateLightSample(s, origin, light);
                float target = luminance(candidate.rgb);

                float mergeWeight = target * r.W *r.M;
                weightSum += mergeWeight;
                resCombined.M += r.M;

                if(mergeWeight > 0){
                    if (nextRandom(rng) < mergeWeight / weightSum){
                        resCombined.lightIndex = r.lightIndex;
                        resCombined.barys = r.barys;
                        selectedTarget = target;
                    }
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
                    Surface neighSurface = loadFromGBuffer(unint2 (neighbor), frame, neighValid, neighIsLight);

                    if(!neighValid || neighIsLight){
                        continue;
                    }
                    if(dot(s.normal, neighSurface.normal) < .9){
                        continue;
                    }

        
                    if(abs(length(s.position - frame.cameraPosition) - length(neighSurface.position - frame.cameraPosition)) > .1 * currDist){
                        continue;
                    }


                    reservoir neighReservoir = pc.reservoirs[neighbor.y * dims.x + neighbor.x];

                    if(neighReservoir.M == 0){
                        continue
                    }
                    LightSample neighlight = lightFromIndex(neighReservoir.lightIndex, neighReservoir.barys, frame.lightCount)
                    DirectLightSample candidate = evaluateLightSample(s, origin, light)
                    
                    target = luminance(candidate.rgb);

                    mergeWeight = target * neighReservoir.W * neighReservoir.M;
                    weightSum += mergeWeight;
                    resCombined.M += neighReservoir.M;

                    if(mergeWeight > 0){
                        if (nextRandom(rng) < mergeWeight / weightSum){
                            resCombined.lightIndex = r.lightIndex;
                            resCombined.barys = r.barys;
                            selectedTarget = target;
                        }
                    }
                    usedPixels[usedPixelCount] = pixel;
                    usedPixelCount++;
                }
                if(selectedTarget == 0.0){
                    resCombined.W = 0.0;
                    float Z = 0.0;

                    
                    for(int i = 0; i < usedPixelCount; i++){
                        bool usedPixelValid, usedPixelIsLight;
                        
                        Surface usedPixelSurface = loadFromGBuffer(unint2 (usedPixeld[i]), frame, usedPixelValid, usedPixelIsLight);
                        float3 usedPixelOrigin = offsetRayOrigin(usedPixelSurface.position, usedPixelSurface.geometricNormal);
                        if(luminance(evaluateLightSample(usedPixelSurface, usedPixelOrigin, lightFromIndex(pc.reservoirs[usedPixels[i].y * dims.x + usedPixels[i].x].lightIndex, pc.reservoirs[usedPixels[i].y * dims.x + usedPixels[i].x].barys)).rgb) > 0.0){
                            Z += pc.reservoirs[usedPixels[i].y * dims.x + usedPixels[i].x].M;
                        }
                    }
                    resCombined.W = (Z > 0.0) ? weightSum / (Z * selectedTarget) : 0.0;
                    LightSample selectedLight = lightFromIndex(resCombined.lightIndex, resCombined.barys, frame.lightCount);
                    DirectLightSample candidate = evaluateLightSample(s, origin, light);
                    if ((luminance(candidate.rgb) == 0.0) || (!isVisible(origin, candidate.direction, candidate.distance * 0.999))) {
                        color = float3(0.0);
                    } else {
                        color = candidate.rgb * resCombined.W;
                    }
                }
                else{
                    color = float3(0.0);
                }
                //step5
                LightSample light = lightFromIndex(r.lightIndex, r.barys, frame.lightCount);
                DirectLightSample candidate = evaluateLightSample(s, origin, light);
                if ((luminance(candidate.rgb) == 0.0) || (!isVisible(origin, candidate.direction, candidate.distance * 0.999))) {
                    color = float3(0.0);
                } else {
                    color = candidate.rgb * resCombined.W;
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






// AI generated pseudocode for Eyal. Remove for final.
/*
  SPATIAL REUSE (replaces the "shade own reservoir" part of rayGen above)

  Prerequisite (C++ side): spatialNeighbors, spatialRadius and restirBiased are in RenderSettings
  but not in FrameUniforms yet. Add them there (and update the FrameUniforms static_assert)
  so this shader can read frame.spatialNeighbors etc.

  rayGen:
      rng = initRng(pixel, dims, frameIndex XOR some constant)   // must differ from pass A's seed

      load this pixel's surface s from the G-buffer
      if miss    -> color = sky, go to ACCUMULATE
      if emitter -> color = emission (front face only), go to ACCUMULATE

      // ---- 1. start an empty combined reservoir ----
      combined = { sample = none, weightSum = 0, M = 0 } (see Reservoir declaration, GpuStructs line 83)
      selectedTarget = 0
      usedPixels = []                       // remember which reservoirs were merged (for bias correction)

      // ---- 2. merge this pixel's own reservoir first ----
      own = reservoirs[pixel]
      merge(own) into combined              // see MERGE below
      add pixel to usedPixels

      // ---- 3. merge k random neighbors ----
      repeat spatialNeighbors times:
          offset = random point in a disk of radius spatialRadius (pixels)
          q = pixel + offset
          skip if q is outside the image, or q == pixel

          load neighbor surface sq from the G-buffer at q
          skip if sq is a miss or an emitter
          skip if surfaces are too different:
              normals differ too much       (e.g. dot(n, nq) < ~0.9)
              depths differ too much        (e.g. |dist - distq| > ~10% of dist)

          rq = reservoirs[q]
          skip if rq.M == 0
          merge(rq) into combined
          add q to usedPixels

      // ---- 4. finalize W of the combined reservoir ----
      if selectedTarget == 0: W = 0
      else:
          // bias correction: only count reservoirs whose surface COULD have produced the chosen sample
          Z = 0
          for each p in usedPixels:
              if targetPdf(surface at p, chosen sample) > 0: Z += reservoirs[p].M (see notes section at bottom)
          W = (Z > 0) ? weightSum / (Z * selectedTarget) : 0

      // ---- 5. shade with ONE shadow ray ----
      rebuild the light point from (chosen lightIndex, barys)
      contribution = evaluateLightSample(s, chosen light point)  // unshadowed f * Le * G (defined in direct_lighting.slangh)
      color = visible(s -> light point) ? contribution * W : 0 (there is an isVisible function, used in line 49 of restir.slangh)

  ACCUMULATE: // can be brought out into own function, see lines 69-77 above
      same lerp into gImages[kSlotAccumulation] as now

  MERGE(inout reservoir r) into combined: // separate function 
      // re-evaluate r's sample at THIS pixel's surface, not at the neighbor's
      t = targetPdf(s, r.lightIndex, r.barys)        // luminance of unshadowed contribution at s
      w = t * r.W * r.M
      weightSum += w
      combined.M += r.M
      if w > 0 and random() < w / weightSum:
          chosen sample = (r.lightIndex, r.barys)
          selectedTarget = t

  Notes:
    - DO NOT WRITE TO pc.reservoirs; neighbors are reading them in this same dispatch.
    - with spatialNeighbors = 0 this reduces to the current own-reservoir shading (good sanity check).
    - targetPdf(surface, lightIndex, barys) = luminance(evaluateLightSample(surface, offset origin, lightFromIndex(lightIndex, barys)).rgb). 
        - Worth adding to restir.slangh, since steps 3, 4 and MERGE all use it.
*/
