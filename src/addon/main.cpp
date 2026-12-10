// GW2BuffWatch: Nexus entry point.
//
// Nexus finds the exported GetAddonDef, reads the definition, then calls Load (on startup or when you enable the
// addon) and Unload (on shutdown, when you disable it, or before a hot reload when the DLL changes on disk).
// Hot reload works only because Unload is defined and undoes everything Load did (plan step 0.4).

#include "Version.h"
#include "nexus/Host.h"
#include "ui/DebugWindow.h"

#include <Nexus.h>
#include <imgui.h>

#include <cstdint>

// Compile-time checks that the vendored and fetched headers are the versions this code is written for.
static_assert(NEXUS_API_VERSION == 6, "Nexus.h: expected API version 6");
static_assert(IMGUI_VERSION_NUM == 18000, "ImGui must be 1.80, the version Nexus is built with");

namespace
{
    // Unique addon ID. Nexus stores the addon's settings (loaded or not, ...) under it, so never change it.
    // Random, with the top bit set: Nexus's convention for addons not listed on raidcore.gg ("negative" ID).
    constexpr uint32_t kSignature = 0xEB36B19F;

    void AddonLoad(AddonAPI_t* api)
    {
        bw::nexus::Attach(api);

        api->GUI_Register(RT_Render, bw::ui::RenderDebugWindow);
        api->GUI_Register(RT_OptionsRender, bw::ui::RenderOptions);
        api->GUI_RegisterCloseOnEscape(bw::ui::kDebugWindowName, bw::ui::DebugWindowVisibleFlag());

        bw::nexus::Log(LOGL_INFO, "Loaded version %s.", BW_VERSION_STRING);
    }

    void AddonUnload()
    {
        AddonAPI_t* api = bw::nexus::Api();
        if (api == nullptr)
        {
            return;
        }

        // Undo Load in reverse order. Anything left registered would point into this DLL after Nexus unloads it.
        api->GUI_DeregisterCloseOnEscape(bw::ui::kDebugWindowName);
        api->GUI_Deregister(bw::ui::RenderOptions);
        api->GUI_Deregister(bw::ui::RenderDebugWindow);

        bw::nexus::Log(LOGL_INFO, "Unloaded.");
        bw::nexus::Detach();
    }

    AddonDefinition_t g_definition = {
        .Signature   = kSignature,
        .APIVersion  = NEXUS_API_VERSION,
        .Name        = "GW2BuffWatch",
        .Version     = {BW_VERSION_MAJOR, BW_VERSION_MINOR, BW_VERSION_PATCH, 0},
        .Author      = "GW2BuffWatch",
        .Description = "Big, configurable overlay icons for chosen boons and effects on you and your target.",
        .Load        = AddonLoad,
        .Unload      = AddonUnload,     // required for hot reload
        .Flags       = AF_None,         // no AF_DisableHotloading
        .Provider    = UP_None,         // no update checks during development
        .UpdateLink  = nullptr,
    };
}

// The only export Nexus needs. extern "C" keeps the name unmangled, so Nexus finds it as "GetAddonDef".
extern "C" __declspec(dllexport) AddonDefinition_t* GetAddonDef()
{
    return &g_definition;
}
