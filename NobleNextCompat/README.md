# NobleNext Compat

**Non-invasive 12.1.5 runtime compatibility patches for upstream third-party addons.**

`NobleNextCompat` is the single place where the NobleNext client bundle adapts
vendored third-party addons to the WoW 12.1.5 client. It does not ship, copy or
modify any upstream file.

## Policy: never edit vendored originals

* `Addons/MogIt` is a byte-identical copy of **MogIt v4.1.7**
  (`AddonsOrig/MogIt-v4.1.7/MogIt`). It is restored from upstream and must not be
  patched in place: no `-rps` version suffix, no extra `## Interface` value, no
  edits under `Core/`, `Modules/` or `Libs/`.
* `Addons/HereBeDragons` is a byte-identical copy of **HereBeDragons
  2.18-release** (`AddonsOrig/HereBeDragons-2.18-release/HereBeDragons`).
* `Addons/UnlimitedChatMessage` is a byte-identical copy of **UnlimitedChatMessage
  1.0.35** (upstream `.toc`, `core.lua`, `stringUtils.lua`, `help.lua`,
  `debugUtils.lua`, `MSA-Tutorials-1.0.lua`, locales and every embedded
  Ace3/ChatThrottleLib file). No file under that directory may be edited.
* The five Lua files vendored by `Addons/NobleNextGM/Libs/HereBeDragons/*`
  (`HereBeDragons-2.0.lua`, `HereBeDragons-Pins-2.0.lua`,
  `HereBeDragons-Migrate.lua`, `LibStub/LibStub.lua`,
  `CallbackHandler-1.0/CallbackHandler-1.0.lua`) are synchronized byte-for-byte
  with the same upstream release.

All 12.1.5 fixes are applied **at runtime** from this addon, idempotently, via
wrappers/hooks/replacements of globals and library functions. Removing the
`NobleNextCompat` folder therefore returns every vendor tree to upstream
behaviour without leaving a diff behind.

## Layout

| File | Purpose |
| --- | --- |
| `NobleNextCompat.toc` | Interface `120005, 120007, 120100, 120105`; `## OptionalDeps: MogIt, HereBeDragons, NobleNext, UnlimitedChatMessage`. Because OptionalDeps are loaded first, the patches see fully initialized upstream files. |
| `Init.lua` | Creates the `_G.NobleNextCompat` namespace with the `Applied` registry (and `Apply`/`IsApplied` helpers). No game state is touched at load time. |
| `Patches/MogIt.lua` | Runtime 12.1.5 patches for pristine MogIt v4.1.7. Silently returns when `_G.MogIt` is absent. |
| `Patches/UnlimitedChatMessage.lua` | Runtime 12.1.5 patches for pristine UnlimitedChatMessage 1.0.35. Silently returns when the addon is absent. |
| `README.md` | This document. |

## Patches for MogIt v4.1.7

Applied by `Patches/MogIt.lua` (keys recorded in `NobleNextCompat.Applied`):

1. `UIDropDownMenu_Counting` — provide no-op `UIDropDownMenu_StartCounting` /
   `UIDropDownMenu_StopCounting` globals when the 12.1.5 client removed them.
   `MogIt/Libs/Libra/Dropdown.lua` calls both from its scroll-arrow scripts.
2. `GetItemLinkFromSource` — nil-safe reimplementation of
   `mog:GetItemLinkFromSource(source)` that keeps upstream's cache semantics and
   tolerates a missing `C_TransmogCollection.GetAppearanceSourceInfo` result.
3. `HasItem` — nil-safe `mog:HasItem(sourceID, includeAlternate)`: skips alternate
   sources without info and requires both `itemClassID` and `itemSubclassID` to
   match the base item.
4. `AddTransmogCategoryCollection` — guards the category slot lookup, tolerates
   `nil` appearance/source collections, and rebuilds `categoryModule.list`
   atomically (no duplicate source IDs on repeated builds).
5. `Set_OnClick` — intercepts only Shift+LeftButton to insert the set link
   through `ChatFrameUtil.InsertLink` (with `ChatEdit_InsertLink` fallback);
   every other branch is delegated to the pristine upstream handler.
6. `createOptions` — wraps `mog.createOptions` for the duration of its call and
   suppresses the spare empty root `"MogIt"` canvas category registered by
   upstream, while letting `AceConfigDialog:AddToBlizOptions` registrations
   through (their AceGUI frame carries `frame.obj`). Remembers the real root as
   `mog.optionsCategory` and backfills `mog.settingsCategoryID`.
7. `LibItemInfo-1.0` — wraps the library's cache `__index`: on a cache miss it
   calls `C_Item.RequestLoadItemDataByID(itemID)` under `pcall` so uncached and
   custom server items load on 12.1.5.

## Patches for UnlimitedChatMessage 1.0.35

Applied by `Patches/UnlimitedChatMessage.lua` (keys recorded in
`NobleNextCompat.Applied`). The target object is found through
`LibStub("AceAddon-3.0")` + `AceAddon:GetAddon("UnlimitedChatMessage", true)`;
without the addon the file returns silently (no errors, no `Applied`/`Failed`
keys).

1. `UCM_CommandPrefixSplit` — long or multiline role-play server commands are
   re-split prefix-aware. UCM (`core.lua:298`) splits any message into `<=255`
   byte chunks but keeps `.nnsay ` / `.npc say ` / `.npc whisper <target> `
   only on the first chunk, so the server runs just the first line as a
   command. The wrapper:
   * only reacts to strings with `#msg > 255` or an embedded newline, and never
     while `InCombatLockdown()` (UCM's own protected-call/taint protection stays
     authoritative and handles the message);
   * recognises `.nnsay `, `.nnsayemote `, `.nnemote `, `.nnyell `,
     `.npc say `, `.npc yell `, `.npc textemote `, `.npc whisper <target> `,
     `.pet say `, `.pet emote `, `.rps say ` and `.rps emote ` (case
     insensitive, target kept for whisper);
   * splits UTF-8-safely, prefers whitespace boundaries, keeps item links
     (`|cXXXXXX|H...|h...|h|r`) atomic and never leaves a `\n` inside a chunk;
   * prefers `LibStub("NobleNextLib-1.0").Runtime.Util.ExtractSpeechPrefix` /
     `SplitPrefixedMessage` when that library is loaded, validates their output
     and falls back to an equivalent built-in implementation otherwise;
   * sends each prefixed chunk through
     `ChatThrottleLib:SendChatMessage("ALERT", "UCM", chunk, chatType, language,
     channel)` (or the pristine `self.hooks[C_ChatInfo].SendChatMessage` when
     ChatThrottleLib is unavailable), preserving `chatType`, `language` and the
     whisper target in `channel`;
   * delegates every other message to the pristine `ucm:SendChatMessage`.
2. `UCM_Settings12_1_5` — `/ucm` no longer calls the removed 12.1.5 global
   `InterfaceOptionsFrame_OpenToCategory` (`core.lua:84`). `ucm.MySlashProcessorFunc`
   is wrapped: on a legacy client the original handler still runs; on 12.1.5 the
   settings panel is opened through `Settings.OpenToCategory(coreOpts)` and, if
   that API is unavailable, through `AceConfigDialog:Open("UnlimitedChatMessage")`.
   With neither API the slash command stays silent instead of raising a Lua
   error.

Both wrappers are idempotent and never touch a vendor byte: removing
`NobleNextCompat` restores stock UnlimitedChatMessage behaviour.

## Adding a new patch

1. Never touch `Addons/MogIt/**` or `Addons/HereBeDragons/**`.
2. Add a new `Patches/<Addon>.lua` file (load it from the `.toc` after
   `Init.lua`) and guard it with `if type(_G.<Addon>) ~= "table" then return end`.
3. Wrap the patch in `_G.NobleNextCompat:Apply("<stable name>", function() ... end)`
   and return `false` when the prerequisite API is unavailable. The outcome is
   recorded in `NobleNextCompat.Applied` / `NobleNextCompat.Failed`.
4. Make the wrapper idempotent and add a Lua 5.2 runtime check under
   `Addons/tests/fixtures/retail_compat.lua` (scenario `compat`).
