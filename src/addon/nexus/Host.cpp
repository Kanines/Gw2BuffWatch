#include "nexus/Host.h"

#include <Mumble.h>
#include <imgui.h>

#include <cstdarg>
#include <cstdio>

namespace bw::nexus
{
    namespace
    {
        constexpr const char* kLogChannel = "GW2BuffWatch";

        AddonAPI_t* g_api = nullptr;

        // Nexus allocates DataLink resources once and keeps them for the whole session, so a pointer
        // can be cached as soon as it is non-null.
        const Mumble::Data*     g_mumbleLink     = nullptr;
        const Mumble::Identity* g_mumbleIdentity = nullptr;
        const NexusLinkData_t*  g_nexusLink      = nullptr;

        template <typename T>
        const T* Resolve(const T*& cache, const char* identifier)
        {
            if (cache == nullptr && g_api != nullptr)
            {
                cache = static_cast<const T*>(g_api->DataLink_Get(identifier));
            }
            return cache;
        }
    }

    void Attach(AddonAPI_t* api)
    {
        g_api = api;

        // ImGui is linked statically, so this DLL has its own copy of ImGui's global state. Point that copy
        // at the context and allocators Nexus owns: every ImGui call we make then draws into Nexus's frame,
        // and memory ImGui hands between Nexus and us comes from one heap. This is why our ImGui must be
        // exactly the version Nexus is built with (1.80).
        ImGui::SetCurrentContext(static_cast<ImGuiContext*>(api->ImguiContext));
        ImGui::SetAllocatorFunctions(
            reinterpret_cast<void* (*)(size_t, void*)>(api->ImguiMalloc),
            reinterpret_cast<void (*)(void*, void*)>(api->ImguiFree));
    }

    void Detach()
    {
        g_mumbleLink     = nullptr;
        g_mumbleIdentity = nullptr;
        g_nexusLink      = nullptr;
        g_api            = nullptr;
    }

    AddonAPI_t* Api()
    {
        return g_api;
    }

    const Mumble::Data* MumbleLink()
    {
        return Resolve(g_mumbleLink, DL_MUMBLE_LINK);
    }

    const Mumble::Identity* MumbleIdentity()
    {
        return Resolve(g_mumbleIdentity, DL_MUMBLE_LINK_IDENTITY);
    }

    const NexusLinkData_t* NexusLink()
    {
        return Resolve(g_nexusLink, DL_NEXUS_LINK);
    }

    void Log(ELogLevel level, const char* format, ...)
    {
        if (g_api == nullptr)
        {
            return;
        }

        char message[1024];
        va_list args;
        va_start(args, format);
        std::vsnprintf(message, sizeof(message), format, args); // truncates safely, always terminates
        va_end(args);

        g_api->Log(level, kLogChannel, message);
    }
}
