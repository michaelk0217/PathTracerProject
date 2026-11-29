#include "App.h"

#include <chrono>
#include <cstdlib>
#include <filesystem>
#include <string_view>

#include <imgui.h>

#include "../vk/Context.h"
#include "../renderer/Renderer.h"
#include <scene/SceneLoader.h>
#include <app/UiLayer.h>

namespace pt
{
App::App(RenderSettings settings) : m_settings(settings)
{
    pt::Window::Desc windowDesc{};
    m_window = std::make_unique<Window>(windowDesc);

    pt::vk::ContextDesc contextDesc{};
    contextDesc.instanceExtensions = m_window->requiredVulkanInstanceExtensions();
    contextDesc.createSurface = [&](VkInstance i) { return m_window->createVulkanSurface(i); };

    m_ctx = std::make_unique<vk::Context>(contextDesc);

#if defined(PT_SHADER_DIR)
    const std::filesystem::path shaderDir = PT_SHADER_DIR;
#else
    const std::filesystem::path shaderDir = "shaders";
#endif

    m_renderer = std::make_unique<Renderer>(*m_ctx, m_window->framebufferExtent(), shaderDir, m_settings.vsync);
    
    m_ui = std::make_unique<UiLayer>(*m_ctx, m_window->sdlHandle(), m_renderer->swapchainFormat(), m_renderer->swapchainImageCount());
    
    m_window->setEventHook(&UiLayer::processEvent);

    loadScene(m_sceneId, m_sponzaLighting);
}

App::~App()
{
    m_ctx->waitIdle();

    m_window->setEventHook({});
    m_ui.reset();
    m_renderer.reset();
    m_ctx.reset();
    m_window.reset();
}

void App::loadScene(SceneId id, SceneLighting lighting)
{
    if (id == SceneId::CornellBox)
    {
        m_scene = makeCornellBox();
    }
    else if (id == SceneId::Sponza)
    {
        m_scene = loadGltf(std::string(PT_ASSET_DIR) + "/scenes/sponza/Sponza.gltf");
        setUpSponzaLighting(m_scene, lighting);
    }
    else if (id == SceneId::ZeroDay) {
        m_scene = loadGltf(std::string(PT_ASSET_DIR) + "/scenes/zero_day.glb");
    }
    m_sceneId = id;
    m_sponzaLighting = lighting;
}

int App::run()
{
	using clock = std::chrono::steady_clock;
	auto last = clock::now();

    while (m_window->pollEvents()) {
        const auto now = clock::now();
        const float dt = std::chrono::duration<float>(now - last).count();
        last = now;

        if (m_window->isMinimized()) continue;
        if (m_window->consumeResized()) m_renderer->resize(m_window->framebufferExtent());

        if (m_reloadScene)
        {
            loadScene(m_sceneId, m_sponzaLighting);
            m_reloadScene = false;
        }

        ImGuiIO& io = ImGui::GetIO();
        if (m_window->input().rotating) io.ConfigFlags |= ImGuiConfigFlags_NoMouse;
        else io.ConfigFlags &= ~ImGuiConfigFlags_NoMouse;

        m_ui->beginFrame();
        drawUi();
        m_ui->endFrame();

        if (!io.WantCaptureKeyboard) updateCamera(dt);

        m_renderer->renderFrame(m_scene, m_settings,
            [this](VkCommandBuffer cmd, VkImageView view, Extent2D extent) { m_ui->record(cmd, view, extent); });
    }

	return EXIT_SUCCESS;
}

void App::updateCamera(float deltaTime)
{
    const InputState& in = m_window->input();
    vec3 dir(0.0f);
    if (in.forward) dir.z += 1.0f;
    if (in.back) dir.z -= 1.0f;
    if (in.right) dir.x += 1.0f;
    if (in.left) dir.x -= 1.0f;
    if (in.up) dir.y += 1.0f;
    if (in.down) dir.y -= 1.0f;

    bool moved = false;
    if (dir != vec3(0.0f))
    {
        m_scene.camera.move(glm::normalize(dir), deltaTime * (in.fast ? 10.0f : 1.0f));
        moved = true;
    }
    if (in.mouseDelta != vec2(0.0f))
    {
        constexpr float kSensitivity = 0.1f;
        m_scene.camera.rotate(in.mouseDelta.x * kSensitivity, -in.mouseDelta.y * kSensitivity);
        moved = true;
    }

}

void App::drawUi()
{
    const ImGuiIO& io = ImGui::GetIO();

    ImGui::SetNextWindowPos({ 12.0f, 12.0f }, ImGuiCond_FirstUseEver);
    ImGui::Begin("Path Tracer", nullptr, ImGuiWindowFlags_AlwaysAutoResize);

    // --- Performance ---
    m_frameTimesMs[m_frameTimeHead] = io.DeltaTime * 1000.0f;
    m_frameTimeHead = (m_frameTimeHead + 1) % m_frameTimesMs.size();

    const Extent2D fb = m_window->framebufferExtent();
    ImGui::Text("%.1f FPS  (%.2f ms)", io.Framerate, 1000.0f / io.Framerate);
    ImGui::PlotLines("##frametimes", m_frameTimesMs.data(), int(m_frameTimesMs.size()), int(m_frameTimeHead),
        "frame time (ms)", 0.0f, 33.3f, ImVec2(0.0f, 50.0f));
    ImGui::Text("%u x %u%s", fb.width, fb.height, m_settings.vsync ? "  (vsync on: FPS capped)" : "");


    // --- Accumulation ---
    ImGui::Text("%u spp", m_renderer->accumulatedFrames());
    ImGui::SameLine();
    if (ImGui::Button("Reset")) m_renderer->resetAccumulation();

    // --- Accumulation froze for comparison ----
    ImGui::SeparatorText("Render Settings");
    if (ImGui::Checkbox("ReSTIR comparison mode", &m_comparisonMode)) {
        if (m_comparisonMode) {
            m_savedSettings = m_settings;
            m_settings.maxBounces = 0;
            m_settings.lightSampleCount = 1;
        }
        else {
            m_settings.maxBounces = m_savedSettings.maxBounces;
            m_settings.lightSampleCount = m_savedSettings.lightSampleCount;
        }
    }
    if (ImGui::IsItemHovered())
    {
        ImGui::SetTooltip("Direct lighting, 1 light sample");
    }

    // changed with ai
    // integrator selection: kept outside the comparison-mode disabled block so it stays editable
    const char* restirModes[] = { "Off (Monte Carlo)", "RIS only", "RIS + spatial reuse" };
    int restirMode = int(m_settings.restirMode);
    if (ImGui::Combo("ReSTIR DI", &restirMode, restirModes, IM_ARRAYSIZE(restirModes)))
    {
        m_settings.restirMode = RestirMode(restirMode);
    }
    if (ImGui::IsItemHovered())
    {
        ImGui::SetTooltip("Direct lighting at the first hit: plain NEE, single-pass RIS, or RIS with spatial reuse");
    }

    // changed with ai
    ImGui::BeginDisabled(m_settings.restirMode != RestirMode::Spatial);
    const u32 minNeighbors = 0, maxNeighbors = 16;
    ImGui::SliderScalar("Spatial neighbors", ImGuiDataType_U32, &m_settings.spatialNeighbors, &minNeighbors, &maxNeighbors);
    ImGui::SliderFloat("Spatial radius (px)", &m_settings.spatialRadius, 1.0f, 64.0f, "%.0f");
    ImGui::Checkbox("Biased (1/M weights)", &m_settings.restirBiased);
    if (ImGui::IsItemHovered())
    {
        ImGui::SetTooltip("Off = bias-corrected weights. On = plain 1/M (darkens at edges), for A/B comparison");
    }
    ImGui::EndDisabled();

    ImGui::Checkbox("Accumulate", &m_settings.accumulate);
    // ai generated
    ImGui::BeginDisabled(!m_settings.accumulate);
    ImGui::InputScalar("Target frames (0 = no limit)", ImGuiDataType_U32, &m_settings.targetFrames);
    ImGui::EndDisabled();
    if (m_settings.accumulate && m_settings.targetFrames > 0)
    {
        ImGui::Text("%u / %u frames%s", m_renderer->accumulatedFrames(), m_settings.targetFrames,
            m_renderer->accumulatedFrames() >= m_settings.targetFrames ? "  (done)" : "");
    }

    ImGui::BeginDisabled(!m_comparisonMode);
    const u32 minCandidates = 1, maxCandidates = 32;
    ImGui::SliderScalar("ReSTIR candidates", ImGuiDataType_U32, &m_settings.reSTIRCandidateCount, &minCandidates, &maxCandidates);
    ImGui::EndDisabled();

    ImGui::BeginDisabled(m_comparisonMode);

    // --- Light behavior ---
    ImGui::Text("%u emissive triangles", m_renderer->lightCount());
    if (m_renderer->lightCount() > 0)
    {
        const u32 minSamples = 1, maxSamples = 64;
        ImGui::SliderScalar("Light samples", ImGuiDataType_U32, &m_settings.lightSampleCount, &minSamples, &maxSamples);
    }

    const u32 minBounces = 0;
    const u32 maxBounces = 16;
    ImGui::SliderScalar("Max Bounces", ImGuiDataType_U32, &m_settings.maxBounces, &minBounces, &maxBounces);

    ImGui::EndDisabled();

    // --- Scene ---
    ImGui::SeparatorText("Scene");
    int sceneIndex = int(m_sceneId);
    const char* sceneNames[] = { "Cornell box", "Sponza", "ZeroDay"};
    if (ImGui::Combo("Scene", &sceneIndex, sceneNames, IM_ARRAYSIZE(sceneNames))) 
    {
        m_sceneId = SceneId(sceneIndex);
        m_reloadScene = true;
    }

    if (m_sceneId == SceneId::Sponza)
    {
        int lighting = int(m_sponzaLighting);
        bool changed = false;
        changed |= ImGui::RadioButton("Albedo", &lighting, int(SceneLighting::AlbedoOnly));   ImGui::SameLine();
        changed |= ImGui::RadioButton("Area light", &lighting, int(SceneLighting::CeilingLight)); ImGui::SameLine();
        changed |= ImGui::RadioButton("Sun", &lighting, int(SceneLighting::Sun));  ImGui::SameLine();
        changed |= ImGui::RadioButton("Many Lights", &lighting, int(SceneLighting::ManyLights));
        if (changed) { m_sponzaLighting = SceneLighting(lighting); m_reloadScene = true; }
    }

    // --- Debug View ---
    const char* views[] = { "Path traced", "Albedo", "Normals", "Roughness", "Metallic" };
    int v = int(m_settings.debugView);
    if (ImGui::Combo("View", &v, views, IM_ARRAYSIZE(views))) m_settings.debugView = u32(v);

   

    ImGui::SliderFloat("Exposure", &m_settings.exposure, 0.1f, 50.0f, "%.2f", ImGuiSliderFlags_Logarithmic);

    const char* tonemappers[] = { "ACES (per channel)", "ACES (hue preserving)" };
    int tm = int(m_settings.tonemapper);
    if (ImGui::Combo("Tonemap", &tm, tonemappers, IM_ARRAYSIZE(tonemappers))) m_settings.tonemapper = u32(tm);

    ImGui::End();
}
}