// Execute the actual native lookup and addon framing bodies with a small data boundary.
#include <algorithm>
#include <cassert>
#include <cctype>
#include <cstring>
#include <iostream>
#include <map>
#include <string>
#include <string_view>
#include <vector>
using uint32 = unsigned;
using uint8 = unsigned char;
using namespace std::literals;
#define ASSERT assert
#define STRING_VIEW_FMT_ARG(value) value
enum { CONFIG_MAX_RESULTS_LOOKUP_COMMANDS, LANG_COMMAND_LOOKUP_MAX_RESULTS, LANG_GO_ENTRY_LIST_CHAT,
       LANG_GO_ENTRY_LIST_CONSOLE, LANG_COMMAND_NOGAMEOBJECTFOUND, LANG_CMD_INVALID };
static bool Utf8toWStr(std::string_view value, std::wstring& out) { out.assign(value.begin(), value.end()); return true; }
static void wstrToLower(std::wstring& value) { for (auto& c : value) c = std::tolower(c); }
static bool Utf8FitTo(std::string const& value, std::wstring const& token)
{
    std::wstring text;
    Utf8toWStr(value, text);
    wstrToLower(text);
    return text.find(token) != std::wstring::npos;
}
namespace Trinity
{
static std::vector<std::string_view> Tokenize(std::string_view text, char delimiter, bool)
{
    std::vector<std::string_view> out;
    for (size_t start = 0; start < text.size();)
    {
        size_t end = text.find(delimiter, start);
        if (end == text.npos) end = text.size();
        out.push_back(text.substr(start, end - start));
        start = end + 1;
    }
    return out;
}
}
struct GameObjectTemplate { std::string name; };
struct GameObjectLocale { std::vector<std::string> Name; };
using GameObjectTemplateContainer = std::map<uint32, GameObjectTemplate>;
struct ObjectManager
{
    GameObjectTemplateContainer Templates{{100, {"World\\WMO_HOUSE.wmo"}}, {200, {"World\\WMO_rock.wmo"}}, {300, {"WMO hut"}}};
    GameObjectLocale Localized{{"World\\house_wmo.wmo"}};
    auto const& GetGameObjectTemplates() const { return Templates; }
    GameObjectLocale const* GetGameObjectLocale(uint32 id) const { return id == 300 ? &Localized : nullptr; }
};
struct World { uint32 getIntConfig(int) const { return 0; } };
static ObjectManager manager;
static World world;
static ObjectManager* sObjectMgr = &manager;
static World* sWorld = &world;
static void StringReplaceAll(std::string* value, std::string_view from, std::string_view to)
{
    for (size_t pos = 0; (pos = value->find(from, pos)) != std::string::npos; pos += to.size()) value->replace(pos, from.size(), to);
}
class AddonChannelCommandHandler;
using ChatHandler = AddonChannelCommandHandler;
static bool HandleLookupObjectLikeCommand(ChatHandler*, char const*);
class AddonChannelCommandHandler
{
public:
    char const* echo = nullptr;
    bool hadAck = false, humanReadable = false;
    std::vector<std::string> Packets;
    bool ParseCommands(std::string_view);
    void SendSysMessage(std::string_view, bool escapeCharacters = false);
    void SendAck(); void SendOK(); void SendFailed();
    void Send(std::string_view message) { Packets.emplace_back(message); }
    bool HasSentErrorMessage() const { return false; }
    uint8 GetSessionDbLocaleIndex() const { return 0; }
    void* GetSession() const { return (void*)this; }
    bool _ParseCommands(std::string_view command)
    {
        constexpr std::string_view prefix = "lookup object like ";
        assert(command.starts_with(prefix));
        return HandleLookupObjectLikeCommand(this, command.data() + prefix.size());
    }
    void SendSysMessage(int) { SendSysMessage("No gameobjects found!"); }
    void PSendSysMessage(int, uint32) { SendSysMessage("Maximum 100 results."); }
    void PSendSysMessage(int, std::string_view) { SendSysMessage("Invalid command."); }
    void PSendSysMessage(int, uint32 id, char const* name) { SendSysMessage(std::to_string(id) + " - [" + name + "]"); }
    void PSendSysMessage(int, uint32 id, uint32 entry, char const* name)
    {
        SendSysMessage(std::to_string(id) + " - |cffffffff|Hgameobject_entry:" + std::to_string(entry) + "|h[" + name + "]|h|r ");
    }
};
#include "native_lookup.inc"
#include "native_addon.inc"
int main()
{
    AddonChannelCommandHandler handler;
    assert(handler.ParseCommands("i!001lookup object like WMO HOUSE"));
    for (auto const& packet : handler.Packets) std::cout << packet << '\n';
}
