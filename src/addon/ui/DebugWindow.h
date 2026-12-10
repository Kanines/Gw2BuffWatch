// Development window that shows what MumbleLink and Nexus report (plan step 0.5). Later steps use the same
// data for the game-state checks (step 5.2: hide on loading screens, competitive modes, ...).
#pragma once

namespace bw::ui
{
    // Window title. Also the key for Nexus's close-on-Escape, so it must match the ImGui::Begin name.
    inline constexpr const char* kDebugWindowName = "GW2BuffWatch: MumbleLink";

    // The window's visibility flag, for GUI_RegisterCloseOnEscape (Nexus sets it to false on Escape).
    [[nodiscard]] bool* DebugWindowVisibleFlag();

    // RT_Render callback: draws the window when it is visible.
    void RenderDebugWindow();

    // RT_OptionsRender callback: our section in Nexus's options, with a checkbox to show the window.
    void RenderOptions();
}
