// Real command, formatting and layer parser. Replace only the connected player, ACL and database boundary.
#include <cassert>
#include <cstdint>
#include <iostream>
#include <sstream>
#include <vector>
using Tail = std::string_view;
#include <fmt/format.h>
using uint8 = uint8_t;
using uint32 = uint32_t;
using uint64 = uint64_t;
#include "RoleplayLayer.h"
template<class T> using Optional = std::optional<T>;
enum class RoleplayPhaseSpawnType { Creature, GameObject };
enum { SPAWN_TYPE_CREATURE, SPAWN_TYPE_GAMEOBJECT };
namespace rbac { enum { RBAC_PERM_COMMAND_RP_PHASE_LAYER_PLAYER = 3101, RBAC_PERM_COMMAND_RP_PHASE_LAYER_SPAWN = 3102 }; }
constexpr int LANG_COMMAND_RP_PHASE_LAYER_HELP = 11156;
namespace rbac { enum { RBAC_PERM_COMMAND_RP_PHASE_SPAWN_CLEAR = 3044, RBAC_PERM_COMMAND_RP_PHASE_SPAWN_ASSIGN = 3043 }; }
namespace Trinity {
template<class T> Optional<T> StringTo(std::string const& s) {
    T value{};
    auto [end, err] = std::from_chars(s.data(), s.data() + s.size(), value);
    if (err != std::errc{} || end != s.data() + s.size()) return {};
    return value;
}
}
struct Creature {
    uint64 spawn = UINT64_MAX;
    uint64 GetSpawnId() { return spawn; }
    bool IsInWorld() { return true; }
} npc;
struct Player {
    bool targeted = false;
    bool GetTarget() { return targeted; }
    std::string GetName() { return "Player"; }
    bool HaveAtClient(Player*) { return true; }
    bool CanSeeInPhaseContexts(Player*) { return true; }
    bool CanSeeOrDetect(Player*) { return true; }
    uint32 GetMapId() { return 0; }
    bool IsInMap(Player*) { return true; }
    bool HaveAtClient(Creature*) { return true; }
    bool CanSeeInPhaseContexts(Creature*) { return true; }
    bool CanSeeOrDetect(Creature*) { return true; }
    Player* GetSession() { return this; }
    int denied = 0;
    bool HasPermission(int permission) { return permission != denied; }
} actor;
Player other;
namespace ObjectAccessor { Player* FindPlayerByName(std::string const& name) { return name == "Player" ? &other : nullptr; } }
namespace ObjectGuid { constexpr int Empty = 0; }
struct ChatHandler {
    std::string body;
    bool human = false;
    bool IsHumanReadable() { return human; }
    char const* GetTrinityString(int id) { assert(id == 11156); return "layer usage"; }
    bool HasLowerSecurity(Player*, int) { return false; }
    void SendSysMessage(std::string const& msg) { body = msg; }
    Creature* getSelectedCreature() { return &npc; }
    Player* target = nullptr;
    Player* getSelectedPlayer() { return target; }
} chat;
struct SpawnData { uint32 mapId = 0; };
struct Store {
    SpawnData data;
    SpawnData* GetSpawnData(int, uint64 id) { return id == UINT64_MAX ? &data : nullptr; }
} store;
auto* sObjectMgr = &store;
using namespace RoleplayLayer;
struct Manager {
    uint64 bound = 0;
    uint64 GetSpawnPhaseId(RoleplayPhaseSpawnType, uint64) { return bound; }
    Kind lastKind{};
    uint64 lastId{};
    uint32 lastMask{};
    Context state;
    unsigned submitted = 0;
    bool CanManage(auto...) { return true; }
    bool CanEdit(auto...) { return true; }
    uint64 GetPlayerPhaseId(uint64, uint32) { return state.PhaseId; }
    Context GetPlayerContext(uint64, uint32) { return state; }
    Context GetSpawnContext(RoleplayPhaseSpawnType, uint64, uint32) { return state; }
    Result QueueLayerChange(Player*, Kind kind, uint64 id, Context before, uint32 mask) {
        lastKind = kind; lastId = id; lastMask = mask;
        ++submitted;
        return Result::Queued;
    }
} sRoleplayPhaseMgr;
bool RequirePlayer(ChatHandler*, Player*& player) { player = &actor; return true; }
bool ServerStaff(Player*) { return true; }
bool StaffAccess(Player*) { return true; }
uint64 CharacterGuid(Player* p) { return p == &actor ? 17 : 18; }
uint32 AccountId(Player*) { return 1; }
bool Fail(ChatHandler* handler, std::string const& msg) { handler->SendSysMessage(msg); return false; }
struct Groups { bool TryGetGroupSpawnIds(uint64, std::vector<uint64>& ids) { ids.clear(); return false; } } sGobGroupMgr;
bool HandleSpawnClear(ChatHandler*, std::string, uint64, int) { sRoleplayPhaseMgr.bound = 0; return true; }
bool HandleSpawnAssign(ChatHandler*, uint64 phase, std::string, uint64, int) { sRoleplayPhaseMgr.bound = phase; return true; }
#include "layer_command.inc"
int main() {
    auto info = [](std::string type, std::string target) { return HandleLayer(&chat,type,target,"info",{},{}); };
    auto set = [](std::string expected) { return HandleLayer(&chat,"player","self","set","2",expected); };
    assert(info("player","self"));
    std::cout << chat.body << '\n';
    assert(!set("0:18:1") && !set("7:17:1") && !set("0:17:3"));
    actor.denied = 3101;
    assert(!set("0:17:1") && chat.body.find("3101") != std::string::npos);
    assert(info("player","self") && chat.body == "L1 player 0:17:1 1 view");
    actor.denied = 3102;
    assert(info("creature","target"));
    for (auto type : {"creature", "gameobject"}) {
        assert(!HandleLayer(&chat,type,std::to_string(UINT64_MAX),"reset",{},{}));
        assert(chat.body.find("3102") != std::string::npos);
    }
    assert(!info("unknown","self") && chat.body == "layer usage");
    assert(sRoleplayPhaseMgr.submitted == 0 && set("0:17:1"));
    assert(sRoleplayPhaseMgr.lastKind == Kind::Player && sRoleplayPhaseMgr.lastId == 17 && sRoleplayPhaseMgr.lastMask == 2);
    actor.denied = 0;
    assert(sRoleplayPhaseMgr.submitted == 1 && info("player","self"));
    assert(chat.body == "L1 player 0:17:1 1");
    sRoleplayPhaseMgr.state.LayerMask = 4;
    assert(info("creature","target"));
    std::cout << chat.body << '\n';
    assert(!HandleLayer(&chat,"creature","target","set","2",{}));
    npc.spawn = 0;
    assert(!info("creature","target"));
    sRoleplayPhaseMgr.state.LayerMask = 0x80000000u;
    assert(info("gameobject",std::to_string(UINT64_MAX)));
    std::cout << chat.body << '\n';
    chat.human = true;
    assert(info("player","self") && chat.body == "RP 0 / player 17: слои 32");
    auto& mgr = sRoleplayPhaseMgr;
    mgr.state.LayerMask = 1;
    assert(HandleLayerCommand(&chat,"set","2  3  32") && mgr.lastId == 17 && mgr.lastMask == 0x80000006u);
    assert(HandleLayerCommand(&chat,"player","self set 2 0:17:1") && mgr.lastMask == 2);
    assert(!HandleLayerCommand(&chat,"del","1") && !HandleLayerCommand(&chat,"add","33"));
    actor.targeted = true;
    chat.target = &other;
    assert(HandleLayerCommand(&chat,"add","2 3") && mgr.lastId == 18 && mgr.lastMask == 7);
    chat.target = nullptr;
    unsigned writes = mgr.submitted;
    assert(!HandleLayerCommand(&chat,"set","2") && mgr.submitted == writes);
    npc.spawn = UINT64_MAX;
    mgr.state.LayerMask = 7;
    assert(HandleLayerCommand(&chat,"del","1 3") && mgr.lastKind == Kind::Creature && mgr.lastMask == 2);
    constexpr auto go = RoleplayPhaseSpawnType::GameObject;
    assert(HandleSpawnLayers<go>(&chat,"set",UINT64_MAX,"1 2") && mgr.lastKind == Kind::GameObject && mgr.lastMask == 3);
    assert(HandleSpawnPhase<go>(&chat,"add",42,7,{}) && mgr.bound == 7);
    assert(!HandleSpawnPhase<go>(&chat,"add",42,8,{}) && !HandleSpawnPhase<go>(&chat,"del",42,8,{}));
    assert(!HandleSpawnPhase<go>(&chat,"set",42,8,"9") && mgr.bound == 7);
    assert(HandleSpawnPhase<go>(&chat,"set",42,8,{}) && mgr.bound == 8);
    assert(HandleSpawnPhase<go>(&chat,"del",42,8,{}) && mgr.bound == 0);
}
