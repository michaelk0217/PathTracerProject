# Monte Carlo Direct-Lighting Plan for Our Vulkan Path Tracer
**Project:** CSCI 580: PathTracer / ReSTIR
**Purpose:** Document a concrete first step toward Monte Carlo path tracing, referencing Michael's initial `Setup`.

## 1. What I'm looking into

Michael's README already covers how the Vulkan renderer is set up, so I won't repeat all of that here. From the current code, we can cast rays into the Cornell box and get information about what they hit, but the shader is still mainly showing surface normals instead of calculating actual lighting for starter code check.

I think the simplest next step is to start with **Monte Carlo direct-light sampling**. Once we have that working, it can also serve as a baseline for comparing regular light sampling with ReSTIR. **This is our proposed next step, based on the current renderer and what ReSTIR is designed to improve.**

## 2. Monte Carlo light sampling
general idea is that instead of calculating lighting from every possible direction, we take random samples and use their average to estimate the lighting at a point (Shirley et al., 2025).

For our Cornell box, there is an area light on the ceiling which we could randomly choose points on that light, check whether each point is visible from the surface, and estimate how much light reaches it. This would follow the general idea of sampling area lights to calculate direct illumination (Pharr et al. 2016).

It could look something along the lines of this roughly: 
1.  Shoot a camera ray and find the surface it hits.
2.  pick a random point on the ceiling light.
3.  Find the dir and dist from the surface to that point.
4.  Cast a shadow ray to see whether something blocks the light.
5.  If /= blocked, calculate the light contribution.
6.  Repeat this a few times and average the results.

##### *(based on Shirley et al 2025 & Pharr et al. 2016)*

Since this is only a few samples, the image will probably look a bit noisy. We can increase the number of samples to make it more stable, but a con is that it also takes more work to render. 

### The Math 
For the first version, I think we can keep the material diffuse (Lambertian) to make the calculation easier. The formula below is an area-light Monte Carlo estimator, using the geometry and PDF terms discussed in the light-sampling references (Pharr et al., 2016; Shirley et al., 2025).

![Direct Lighting Monte Carlo Estimator](https://i.ibb.co/35CFhpfx/how-many-light-samples-we-take.jpg)


Where:

-   `N` is how many light samples we take.
-   `f_r` is the diffuse material response (`baseColor / pi`).
-   `L_e` is how much light the sampled area light emits.
-   `V` is 1 if the light is visible and 0 if it's blocked.
-   The cosine terms account for the angles of the surface and light.
-   `d` is the distance between the surface and the sampled light point.
-   `p_A` is the probability density of choosing that point on the light. With uniform area sampling, `p_A = 1 / lightArea`.

> Dividing by the probability density function (PDF) is important because it accounts for how likely each light sample is to be selected. Without this weighting system, the lighting estimate could become biased and produce brightness that can be incorrect (Pharr et al., 2016; Shirley et al., 2025).
>   <p align="center"> Cornel box ceiling light with 4 square units </p>

> $$
p_A = \frac{1}{\text{Area}} = \frac{1}{4} = 0.25
$$
> <p align="center"> Suppose the lighting contribution of a sampled point is 2. </p>



> $$
\frac{\text{Contribution}}{\text{PDF}}
= \frac{2}{0.25}
= 8
$$

>We divide by the PDF to account for how the sample was selected.
>
>If some light samples are selected more frequently than others, dividing by their PDF prevents those regions from incorrectly contributing too much brightness.
## 3. Rough pseudocode
This is just for **one surface hit and direct lighting**. It isn't full path tracing with multiple bounces yet. Pseudocode is a suggestion on first implementation for our project. It is **not copied code** from a paper or tutorial. It is based on the sampling steps and probability weighting explained by Pharr et al. (2016) and Shirley et al. (2025).
function estimateDirectLighting(hit, sampleCount):
    totalLighting = (0, 0, 0)

    repeat sampleCount times:
        // Choose a random point on the ceiling area light
        lightPoint = sampleCeilingLight()
        direction = normalize(lightPoint - hit.position)
        distance = length(lightPoint - hit.position)

        surfaceCos = max(0, dot(hit.normal, direction))
        lightCos = max(0, dot(lightNormal, -direction))

        if surfaceCos <= 0 or lightCos <= 0:
            continue

        // Make sure the light isn't blocked by another object
        if traceShadowRay(hit.position, lightPoint) is blocked:
            continue

        diffuse = hit.baseColor / PI
        pdfArea = 1 / lightArea
        geometry = (surfaceCos * lightCos) / (distance * distance)

        contribution = diffuse * lightEmission * geometry / pdfArea
        totalLighting += contribution

    return totalLighting / sampleCount

We would also need a small offset when starting shadow rays so the surface doesn't accidentally hit itself (Pharr et al., 2016 & also Professor Slocum :D ). This is meant to show the algorithm first, not to be ready-to-compile Slang code.

## 4. Where this could go in our current project
Based on the current repo and Michael's README that he setup
-   **[`shaders/integrators/pathtrace_mc.slang`](https://github.com/michaelk0217/PathTracerProject/blob/main/shaders/integrators/pathtrace_mc.slang)** — This looks like the main place to add the light sampling. `rayGen()` starts the rays, and the hit payload gives us the position, normal, and material we need.
-   **`shadowMiss()`** — This already exists as a shader entry point, so we should be able to use shadow rays for visibility checks.
-   **[`src/scene/SceneLoader.cpp`](https://github.com/michaelk0217/PathTracerProject/blob/main/src/scene/SceneLoader.cpp)** — The Cornell box already has a ceiling area light that we can use for the first test.
-   **[`shaders/shared/GpuStructs.h`](https://github.com/michaelk0217/PathTracerProject/blob/main/shaders/shared/GpuStructs.h)** — The material information includes base color and emission, which the light calculation will need.
### Possible implementation order

1.  Add a random-number function in Slang, using a different seed per pixel/sample.
2.  Sample the existing ceiling light and calculate basic diffuse lighting.
3.  Add shadow-ray checks so objects can cast shadows.
4.  Try different sample counts (like 1, 4, 16, and 64) and see how much the noise changes.
5.  Later, add more lights and use this as the regular Monte Carlo baseline for ReSTIR.

## 5. How this connects to ReSTIR
So the first comparison we'd want to make is **regular direct-light sampling vs. ReSTIR direct-light sampling**, with the same scene and roughly the same budgets.

>The Cornell box is a good starting point for checking that the lighting math works. However, since it only has one area light, we'll probably need a scene with more lights to really show where ReSTIR helps. That's our proposed test plan, motivated by the many-light examples in the ReSTIR sources (Anagnostou, 2023; Bitterli et al., 2020).

### First ReSTIR pass at a camera hit

The ReSTIR ray-generation shader traces one camera ray per pixel. A miss returns the sky color and a front-facing emitter returns its emission. At the first non-emissive surface, it samples several points on emissive triangles, keeps one in a local reservoir, and tests that point with the existing shadow ray. A reservoir here is just the selected sample and the running sum of candidate weights. At that hit, rayGen calls `estimateEmissiveDirect(surface, frame, rng, candidateCount)` for the emissive-triangle contribution. [Slang implementation](shaders/integrators/restir_di.slang)

<details>
<summary>Original shader pseudocode</summary>

```text
// Arjun PsuedoCode ReStir
// pick one light sample for the pixel and trace one shadow ray to it

estimateEmissiveDirect(surface, frame, rng, candidateCount)
    if frame.lightCount == 0 or candidateCount == 0: return black
    origin = offsetRayOrigin(surface.position, surface.geometricNormal)
    weightSum = 0
    selected = none

    repeat candidateCount times:
        light = sampleLight(rng, frame.lightCount)
        delta = light.position - origin
        distanceSquared = dot(delta, delta)
        if distanceSquared <= 1e-8 or light.pdfArea <= 0: continue
        direction = delta / sqrt(distanceSquared)

        surfaceCos = max(0, dot(surface.normal, direction))
        lightCos = max(0, dot(light.normal, -direction))
        f = bsdfEval(surface.bsdf, surface.normal, surface.wo, direction)
        rgb = light.emission * f * surfaceCos * lightCos / distanceSquared
        target = luminance(rgb)
        if target <= 0: continue

        weight = target / light.pdfArea
        weightSum += weight
        if nextRandom(rng) < weight / weightSum:
            selected = { direction, distance: sqrt(distanceSquared), rgb, target }

    if selected is none: return black
    if !isVisible(origin, selected.direction, selected.distance * 0.999): return black
    return selected.rgb * weightSum / (candidateCount * selected.target)
```

</details>

**How did we get this point?** `sampleLight()` first picks a triangle. The renderer gives each triangle a probability proportional to its area times its average emitted luminance. It adds those probabilities into a cumulative distribution (CDF) so one random number can pick a triangle. It then picks a point uniformly on that triangle. The triangle has a probability (`pmf`), while the point has a probability density per unit area (`pdfArea = pmf / area`). A triangle picked half the time with an area of two square units gives a density of 0.25 per square unit. [Project light sampler](shaders/common/lights.slangh) · [PBRT on sampling light sources](https://www.pbr-book.org/3ed-2018/Light_Transport_I_Surface_Reflection/Sampling_Light_Sources)

**How does a candidate enter the reservoir?** Estimate its RGB contribution at the hit using the emitted light, material response, two cosines and squared distance, with visibility deferred. Use the luminance of that RGB value as the scalar `target`. A candidate's weight is `target / pdfArea`. Add that weight to the running sum, then replace the current sample with probability `weight / weightSum`. Make a fresh random draw for each replacement decision. [Anagnostou's reservoir walkthrough](https://interplayoflight.wordpress.com/2023/12/17/a-gentler-introduction-to-restir/)

For one pixel, suppose three candidate points arrive in this order.

| Point | pdfArea | Target | Weight | Running sum | Chance to replace | Example random draw | Kept |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| A | 0.50 | 0.50 | 1 | 1 | 1 | 0.42 | A |
| B | 0.25 | 0.75 | 3 | 4 | 3/4 | 0.60 | B |
| C | 0.50 | 1.00 | 2 | 6 | 2/6 | 0.80 | B |

B survives this run. Across repeated draws with these same three candidates, their final selection probabilities are 1/6 for A, 3/6 for B and 2/6 for C.

**How do we use the result?** Trace one shadow ray toward B. If it is blocked, this estimate is zero. If it is visible, multiply B's original RGB by `weightSum / (candidateCount * selected.target)`, here `6 / (3 * 0.75) = 8/3`. This corrects for favoring brighter candidates. Count every proposal, including zero-weight ones. If all weights are zero, return black. With one positive candidate the result reduces to the current estimator, `visible * rgb / pdfArea`. [Bitterli et al., original ReSTIR paper](https://research.nvidia.com/labs/rtr/publication/bitterli2020spatiotemporal/)

The shader build produces `integrators/restir_di.spv` with `rayGen` and the same `miss`, `shadowMiss` and `closestHit` entries as Monte Carlo. The Vulkan integration step is to select this module for the direct-light, accumulation-off comparison. The first pass only needs the reservoir during this pixel's shader invocation. Reusing it across frames would require persistent storage. For a first check in **Sponza → Many Lights**, use the same camera and compare one candidate against one ordinary light sample with zero bounces. The existing **ReSTIR comparison mode** sets those baseline controls. Then try several candidates with one shadow ray and check that the average brightness still agrees with a converged Monte Carlo reference.

## 6. References

Anagnostou, K. (2023, December 17). _A gentler introduction to ReSTIR_. Interplay of Light. [https://interplayoflight.wordpress.com/2023/12/17/a-gentler-introduction-to-restir/](https://interplayoflight.wordpress.com/2023/12/17/a-gentler-introduction-to-restir/)

Bitterli, B., Wyman, C., Pharr, M., Shirley, P., Lefohn, A., & Jarosz, W. (2020). Spatiotemporal reservoir resampling for real-time ray tracing with dynamic direct lighting. _ACM Transactions on Graphics, 39_(4), Article 148. [https://doi.org/10.1145/3386569.3392481](https://doi.org/10.1145/3386569.3392481)


Pharr, M., Jakob, W., & Humphreys, G. (2016). _Physically based rendering: From theory to implementation_ (3rd ed.). Morgan Kaufmann. [https://www.pbr-book.org/3ed-2018/Light_Transport_I_Surface_Reflection/Sampling_Light_Sources](https://www.pbr-book.org/3ed-2018/Light_Transport_I_Surface_Reflection/Sampling_Light_Sources)

Shirley, P., Black, T. D., & Hollasch, S. (2025). _Ray tracing: The rest of your life_ (Version 4.0.2). [https://raytracing.github.io/books/RayTracingTheRestOfYourLife.html](https://raytracing.github.io/books/RayTracingTheRestOfYourLife.html)
