#include "ui/DebugWindow.h"

#include "Version.h"
#include "nexus/Host.h"

#include <Mumble.h>
#include <imgui.h>

#include <cstdarg>
#include <cstdint>
#include <cstring>

namespace bw::ui
{
    namespace
    {
        // Visible after every load while we develop. Saving it comes with the config (plan step 5.3).
        bool g_visible = true;

        // Names in the order of Mumble.h's enums. Unknown values (e.g. new ones after a game update) still
        // show their number.
        constexpr const char* kMapTypes[] = {
            "Auto redirect", "Character creation", "PvP", "GvG", "Instance", "Public", "Tournament", "Tutorial",
            "User tournament", "WvW Eternal Battlegrounds", "WvW Blue Borderlands", "WvW Green Borderlands",
            "WvW Red Borderlands", "WvW Fortune's Vale", "WvW Obsidian Sanctum", "WvW Edge of the Mists",
            "Public (mini)", "Big battle", "WvW Lounge"};
        constexpr const char* kProfessions[] = {
            "None", "Guardian", "Warrior", "Engineer", "Ranger", "Thief", "Elementalist", "Mesmer", "Necromancer",
            "Revenant"};
        constexpr const char* kRaces[]   = {"Asura", "Charr", "Human", "Norn", "Sylvari"};
        constexpr const char* kMounts[]  = {"None", "Jackal", "Griffon", "Springer", "Skimmer", "Raptor",
                                            "Roller Beetle", "Warclaw", "Skyscale", "Skiff", "Siege Turtle"};
        constexpr const char* kUiSizes[] = {"Small", "Normal", "Large", "Larger"};

        const ImVec4 kWarningColor{1.0f, 0.75f, 0.3f, 1.0f};

        template <size_t N>
        const char* NameOf(const char* const (&names)[N], unsigned value)
        {
            return value < N ? names[value] : "unknown";
        }

        const char* YesNo(bool value)
        {
            return value ? "yes" : "no";
        }

        void Section(const char* title)
        {
            ImGui::Spacing();
            ImGui::TextUnformatted(title);
            ImGui::Separator();
        }

        // One "label   value" line; values line up in a column that scales with the font.
        void Row(const char* label, _Printf_format_string_ const char* format, ...)
        {
            ImGui::TextDisabled("%s", label);
            ImGui::SameLine(ImGui::GetFontSize() * 9.0f);

            va_list args;
            va_start(args, format);
            ImGui::TextV(format, args);
            va_end(args);
        }

        // MumbleLink's uiTick goes up every game frame. If it stops changing, the rest of the data is old.
        bool IsTickLive(uint32_t tick)
        {
            static uint32_t lastTick  = 0;
            static double   changedAt = 0.0;

            const double now = ImGui::GetTime();
            if (tick != lastTick)
            {
                lastTick  = tick;
                changedAt = now;
            }
            return tick != 0 && now - changedAt < 1.0;
        }

        void RenderMumbleLink(const Mumble::Data* link)
        {
            Section("MumbleLink");
            if (link == nullptr)
            {
                ImGui::TextColored(kWarningColor, "Not available: Nexus has not shared %s.", DL_MUMBLE_LINK);
                return;
            }

            const Mumble::Context& context = link->Context;
            const auto mapType = static_cast<unsigned>(context.MapType);

            Row("UI tick", "%u (%s)", link->UITick, IsTickLive(link->UITick) ? "updating" : "not updating");
            Row("Build ID", "%u", context.BuildID);
            Row("Map ID", "%u", context.MapID);
            Row("Map type", "%s (%u)", NameOf(kMapTypes, mapType), mapType);
            Row("Competitive", "%s", YesNo(context.IsCompetitive != 0));
            Row("In combat", "%s", YesNo(context.IsInCombat != 0));
            Row("Mount", "%s", NameOf(kMounts, static_cast<unsigned>(context.MountIndex)));
            Row("Map open", "%s", YesNo(context.IsMapOpen != 0));
            Row("Game focused", "%s", YesNo(context.IsGameFocused != 0));
            Row("Typing", "%s", YesNo(context.IsTextboxFocused != 0));
        }

        void RenderIdentity(const Mumble::Identity* identity)
        {
            Section("Identity (parsed by Nexus)");
            if (identity == nullptr)
            {
                ImGui::TextColored(kWarningColor, "Not available: Nexus has not shared %s.", DL_MUMBLE_LINK_IDENTITY);
                return;
            }

            const auto profession = static_cast<unsigned>(identity->Profession);
            // Name is a fixed char array: print at most its size, in case it is not terminated.
            const int nameLength = static_cast<int>(strnlen(identity->Name, sizeof(identity->Name)));

            Row("Character", "%.*s", nameLength, identity->Name);
            Row("Profession", "%s (%u)", NameOf(kProfessions, profession), profession);
            Row("Specialization", "%u", identity->Specialization);
            Row("Race", "%s", NameOf(kRaces, static_cast<unsigned>(identity->Race)));
            Row("UI size", "%s", NameOf(kUiSizes, static_cast<unsigned>(identity->UISize)));
        }

        void RenderNexusLink(const NexusLinkData_t* link)
        {
            Section("Nexus");
            if (link == nullptr)
            {
                ImGui::TextColored(kWarningColor, "Not available: Nexus has not shared %s.", DL_NEXUS_LINK);
                return;
            }

            Row("In gameplay", "%s", YesNo(link->IsGameplay));
            Row("Screen", "%u x %u, scaling %.2f", link->Width, link->Height, link->Scaling);
        }
    }

    bool* DebugWindowVisibleFlag()
    {
        return &g_visible;
    }

    void RenderDebugWindow()
    {
        if (!g_visible)
        {
            return;
        }

        if (ImGui::Begin(kDebugWindowName, &g_visible, ImGuiWindowFlags_AlwaysAutoResize | ImGuiWindowFlags_NoCollapse))
        {
            RenderMumbleLink(nexus::MumbleLink());
            RenderIdentity(nexus::MumbleIdentity());
            RenderNexusLink(nexus::NexusLink());

            ImGui::Spacing();
            ImGui::TextDisabled("GW2BuffWatch %s", BW_VERSION_STRING);
        }
        ImGui::End(); // always paired with Begin, even when Begin returns false (window collapsed or hidden)
    }

    void RenderOptions()
    {
        ImGui::Checkbox("Show the MumbleLink debug window", &g_visible);
        ImGui::TextDisabled("GW2BuffWatch %s, development build", BW_VERSION_STRING);
    }
}
