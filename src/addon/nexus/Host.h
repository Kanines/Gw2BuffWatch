// The addon's single point of contact with Nexus: keeps the AddonAPI_t pointer, connects our ImGui to
// Nexus's, gives access to the data Nexus shares (DataLink), and logs to Nexus's log.
#pragma once

#include <Nexus.h>

namespace Mumble
{
    struct Data;
    struct Identity;
}

namespace bw::nexus
{
    // Called first in Load: stores the API and points our ImGui at Nexus's context and allocators.
    void Attach(AddonAPI_t* api);

    // Called last in Unload: forgets the API and every cached pointer.
    void Detach();

    // The API passed to Load, or nullptr outside Load..Unload.
    [[nodiscard]] AddonAPI_t* Api();

    // Data shared by Nexus. Each can be nullptr (not shared yet, or outside Load..Unload): always check.
    [[nodiscard]] const Mumble::Data*     MumbleLink();     // DL_MUMBLE_LINK: the raw MumbleLink block
    [[nodiscard]] const Mumble::Identity* MumbleIdentity(); // DL_MUMBLE_LINK_IDENTITY: its JSON, parsed by Nexus
    [[nodiscard]] const NexusLinkData_t*  NexusLink();      // DL_NEXUS_LINK: screen size, scaling, IsGameplay

    // printf-style logging to Nexus's log window and <GW2_DIR>\addons\Nexus\Nexus.log.
    void Log(ELogLevel level, _Printf_format_string_ const char* format, ...);
}
