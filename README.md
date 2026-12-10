# PathTracer: Monte Carlo Path Tracing & ReSTIR DI
 
A real-time GPU path tracer built on **Vulkan 1.3 hardware ray tracing**, written in C++20 and **Slang**. It renders glTF 2.0 scenes with a physically based material model and compares two direct-lighting integrators: a progressive **Monte Carlo path tracer** and **ReSTIR DI** (resampled importance sampling with spatial reuse).
 
<!-- Add a screenshot here, e.g. ![Zero Day, ReSTIR DI + spatial reuse](docs/zeroday.png) -->
 ![Zero Day, ReSTIR DI + spatial reuse](docs/images/ris_spatial_10000.png)
---
 
## Features
 
### Integrators
- **Monte Carlo path tracer**: multi-bounce path tracing with next event estimation (NEE) over all emissive triangles, BSDF importance sampling, Russian roulette, and a directional sun with sky light.
- **ReSTIR DI: RIS**: resampled importance sampling of light candidates with per-pixel reservoirs; one shadow ray per pixel.
- **ReSTIR DI: RIS + spatial reuse**: a G-buffer pass builds reservoirs, then a second pass merges reservoirs from neighboring pixels (normal and depth rejection, bias-corrected weights).
- **Progressive accumulation** with automatic reset on camera, scene, resolution or setting changes, and an optional frame target.
- **Comparison mode**: direct lighting only, one light sample per pixel, no accumulation, for equal-sample comparisons against ReSTIR.
 
### Lighting and materials
- **Emissive triangle light list**: every emissive triangle is a light, selected in proportion to its power (CDF + binary search); emissive textures are averaged per triangle.
- **glTF metallic-roughness BSDF**: Lambertian diffuse + Cook–Torrance GGX specular (height-correlated Smith, Schlick Fresnel), visible-normal GGX sampling.
- **Textures**: base color, normal, metallic-roughness and emissive maps; sRGB vs linear formats by usage; normal mapping with per-triangle tangents.
- **Tonemapping**: exposure, ACES (per channel) or hue-preserving ACES.
 
### Scenes and tools
- **Scenes**: procedural Cornell box (metal, gold and plastic objects), Sponza with four lighting setups (texture only, area light, sun + sky, 64-light grid), and Zero Day (~10k emissive triangles, local only; see [Assets](#assets)).
- **Debug views**: albedo, normals, roughness, metallic.
- **Dear ImGui interface**: FPS and frame-time graph, sample counter, integrator and scene switching, all render settings.
 
---
 
## Requirements
 
| Requirement | Notes |
|---|---|
| Windows 10/11 | Developed with MSVC |
| GPU with hardware ray tracing | NVIDIA RTX 20-series or newer, AMD RX 6000 or newer, or Intel Arc, with a current driver (Vulkan 1.3) |
| Visual Studio 2026 or 2022 | "Desktop development with C++" workload |
| CMake ≥ 3.25 | The `vs2026` preset needs CMake ≥ 4.2 (or the CMake bundled with VS 2026) |
| [Vulkan SDK](https://vulkan.lunarg.com) ≥ 1.4.328 | Sets `VULKAN_SDK`; provides `slangc` and the libraries below |
 
**Vulkan SDK components:** in the SDK installer (or `maintenancetool.exe` → *Add or remove components*), select **Volk**, **Vulkan Memory Allocator**, **GLM** and **SDL**. Restart Visual Studio or your terminal after installing so `VULKAN_SDK` is picked up.
 
Dear ImGui is downloaded at configure time (needs internet on the first configure). tinygltf and stb_image are vendored in `third_party/`.
 
---
 
## Build
 
### Visual Studio
```powershell
git clone https://github.com/michaelk0217/PathTracerProject.git
cd PathTracerProject
cmake --preset vs2026          # or vs2022
```
Open `build/vs2026/PathTracer.sln`, set **PathTracer** as the startup project, and press F5. Shaders compile automatically as part of the build.
 
### Command line
```powershell
cmake --preset vs2026
cmake --build --preset vs2026-release      # or vs2026-debug
.\build\vs2026\bin\RelWithDebInfo\PathTracer.exe
```
 
### CMake options
| Option | Default | Effect |
|---|---|---|
| `PT_ENABLE_VALIDATION` | `ON` | Enable Vulkan validation layers |
| `PT_COMPILE_SHADERS` | `ON` | Compile Slang shaders to SPIR-V at build time |
| `PT_WITH_IMGUI` | `ON` | Build Dear ImGui (required for the interface) |
| `PT_WARNINGS_AS_ERRORS` | `OFF` | Treat compiler warnings as errors |
 
Use **RelWithDebInfo** for performance measurements; Debug builds with validation are much slower. Turn vsync off (`RenderSettings::vsync`) before timing.
 
### Zero Day GLB scene download
[Google Drive Link](https://drive.google.com/drive/folders/1lZV6Qsr4KVU75eZ5fbwAYbOXfnvKC1jj?usp=sharing)

Place the zero_day.glb file inside assets/scenes folder to load zero day scene within the program.

---
 
## Usage
 
### Controls
| Input | Action |
|---|---|
| W / A / S / D | Move |
| E / Q | Up / down |
| Left Shift | Move faster |
| Right mouse drag | Look around |
| Esc | Quit |
 
### Interface
- **ReSTIR DI**: `Off` (Monte Carlo), `RIS only`, `RIS + spatial reuse`; candidates, spatial neighbors and radius.
- **ReSTIR comparison mode**: switches to 0 bounces, 1 light sample, no accumulation.
- **Accumulate / Target frames**: progressive refinement, optionally stopping at N frames.
- **Light samples / Max bounces**: Monte Carlo settings.
- **Scene / lighting**: Cornell box, Sponza (albedo, area light, sun, many lights), Zero Day.
- **View**: path traced, albedo, normals, roughness, metallic.
- **Exposure / Tonemap**: display only; does not reset accumulation.
 
---
 
## Architecture
 
The code is split into layers; each depends only on the layers below it. The scene layer has no Vulkan dependency (enforced by the build).
 
```
app        App (main loop), UiLayer (Dear ImGui)
 │
renderer   Renderer (frame loop, passes), GpuScene (Scene → GPU buffers, BLAS/TLAS, light list)
 │      \
vk       scene     vk: Vulkan wrappers         scene: CPU-only Scene, Camera, glTF loader
 │       │
platform │         SDL3 window and input
 │       │
core ────┘         logging, asserts, math types (GLM)
```
 
### Frame flow
```
GpuScene::sync      upload only what changed (dirty flags): geometry → BLAS, instances → TLAS, materials, textures, lights
Renderer::renderFrame
  ├─ Monte Carlo:      pathtrace_mc        (ray tracing pipeline)
  ├─ RIS:              restir_di           (ray tracing pipeline)
  ├─ RIS + spatial:    restir_gbuffer  →  restir_spatial
  ├─ tonemap           (compute)  accumulation → display image
  ├─ blit to swapchain, ImGui overlay
  └─ submit (timeline semaphore, 2 frames in flight) → present
```
 
### Vulkan backend
- Vulkan 1.3 via **volk**, memory via **VMA**, synchronization2 barriers with tracked image states.
- **Bindless**: one descriptor set with a texture array, storage images and the TLAS, bound once per frame.
- **Buffer device addresses**: frame uniforms, meshes, materials, lights and reservoirs are passed to shaders as 64-bit pointers in push constants.
- **Hardware ray tracing**: `VK_KHR_acceleration_structure` + `VK_KHR_ray_tracing_pipeline`; one BLAS per mesh, one TLAS of instances; raygen, miss, shadow-miss and closest-hit shaders with a shader binding table.
 
### Shaders (`shaders/`)
| File | Purpose |
|---|---|
| `integrators/pathtrace_mc.slang` | Monte Carlo path tracer |
| `integrators/restir_di.slang` | Single-pass RIS |
| `integrators/restir_gbuffer.slang` | G-buffer + initial reservoirs |
| `integrators/restir_spatial.slang` | Spatial reuse and shading |
| `passes/tonemap.slang` | Exposure, ACES, sRGB |
| `common/bindings.slangh` | Bindless resources, push constants, surface fetch |
| `common/bsdf.slangh` | GGX + Lambert BSDF: eval, pdf, sample |
| `common/lights.slangh` | Emissive triangle sampling |
| `common/direct_lighting.slangh` | Surface evaluation, shadow rays, light evaluation |
| `common/restir.slangh` | Reservoir building and RIS |
| `common/sampling.slangh` | RNG, orthonormal basis, cosine sampling, ray offsets |
| `shared/GpuStructs.h` | Structs shared by C++ and Slang (size-checked in `GpuStructsCheck.cpp`) |
 
### Repository layout
```
CMakeLists.txt, CMakePresets.json
cmake/          Dependencies (from VULKAN_SDK), shader compilation, compiler options
src/
  core/         Types, logging, asserts
  platform/     Window and input (SDL3)
  vk/           Context, swapchain, resources, bindless, pipelines, acceleration structures, samplers
  scene/        Scene, camera, glTF loader, procedural scenes
  renderer/     Renderer, GpuScene, render settings
  app/          main, App, UiLayer
shaders/        Slang shaders (see above)
assets/scenes/  Sponza and other glTF scenes
dummy_images/   1×1 fallback textures for materials without maps
third_party/    tinygltf (+ stb_image)
```
 
---
 
## Assets
 
- **Sponza** and the Cornell box work out of the box.
- **Zero Day** is not in the repository (≈360 MB, separate license). Download it from [NVIDIA ORCA](https://developer.nvidia.com/orca/beeple-zero-day), convert the FBX to glTF in Blender (glTF Binary, no Draco compression, textures as PNG), and save it as `assets/scenes/zero_day.glb`. That path is git-ignored. You may also download the glb file through [Google Drive link](https://drive.google.com/drive/folders/1lZV6Qsr4KVU75eZ5fbwAYbOXfnvKC1jj?usp=sharing).
 
---
 
## Known limitations
- ReSTIR DI has **no temporal reuse**, and covers **direct light at the first hit only**.
- Spatial reuse does not test neighbor visibility (only the final shadow ray does).
- The Monte Carlo renderer has **no MIS**; roughness is clamped to ≥ 0.1.
- Single-scattering GGX (slight energy loss on rough metals); no transmission or alpha masking.
- Tangents are computed per triangle (the glTF `TANGENT` attribute is not loaded).
 
---
 
## Troubleshooting
| Problem | Fix |
|---|---|
| `VULKAN_SDK environment variable is not set` | Install the SDK, then restart Visual Studio / the terminal |
| CMake: a component was not found in the Vulkan SDK | Add it via the SDK's `maintenancetool.exe` |
| Generator "Visual Studio 18 2026" not found | Use the `vs2022` preset, or CMake ≥ 4.2 |
| "No GPU with Vulkan 1.3 + KHR ray tracing found" | The GPU or driver lacks hardware ray tracing; update the driver |
| Shader build "exited with code -1" | The `slangc` error is a few lines above in the Output window |
| Low FPS | Use RelWithDebInfo, disable validation, lower light samples or bounces |
 
---
 
## Team
| Member | Main contributions |
|---|---|
| Michael Kim | Vulkan backend, CPU/GPU architecture, renderer, Monte Carlo path tracer, BSDF, light list, UI |
| Arjun Krishnan | glTF loading, G-buffer and reservoir storage, spatial reuse |
| Eyal Tzur | Shadow rays, spatial reuse |
| Jacky Liu | RIS shader and reservoir weights |
 
---
 
## Acknowledgements and references
- B. Bitterli et al., *Spatiotemporal Reservoir Resampling for Real-Time Ray Tracing with Dynamic Direct Lighting*, SIGGRAPH 2020.
- J. Talbot et al., *Importance Resampling for Global Illumination*, EGSR 2005.
- M. Pharr, W. Jakob, G. Humphreys, *Physically Based Rendering*, 4th ed., 2023.
- M.-K. Lefrançois, [NVIDIA Vulkan Ray Tracing Tutorial](https://nvpro-samples.github.io/vk_raytracing_tutorial_KHR/).
- Libraries: Vulkan SDK, volk, Vulkan Memory Allocator, GLM, SDL3, Slang, Dear ImGui, tinygltf, stb_image.
- Assets: Sponza (Crytek / Khronos glTF Sample Models), Zero-Day by Beeple (NVIDIA ORCA).
 
Parts of the code and build scripts were written with AI assistance; that code is marked with comments in the source.
 