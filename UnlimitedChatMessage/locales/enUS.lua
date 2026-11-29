local L = LibStub("AceLocale-3.0"):NewLocale("UnlimitedChatMessage", "enUS", true)

L["Core"] = true;  
L["Enable"] = true;
L["EnableDisableAddon"] = "Enables / Disables the addon";

L["ConfirmLongMessages"] = "Confirm Long Messages";
L["ShowConfirmWindow"] = "Show a confirm window when splitting message into %d+ lines.";

L["FloodProtection"] = "Your message will be split into %d parts.\nTo prevent flood disconnection, your outgoing messages may pause every 10 lines.\nContinue?";


L["Multi-line support"] = true;
L["ChatBoxMultiline"] = "Permanently set chatbox to be multi-line, then send each new line as it's own message.\nNote this breaks chat history (alt+up).";

L["MultiLineSupport"] = "Please note, enabing 'multi-line support' breaks the chatbox's previous message history (alt+up).";

L["/ml temp multi-line"] = true;
L["Typing /ml temporarily sets chatbox to multi-line."] = true

L["Editbox temporarily set to multiline."] = true;

L["SplitEmotes"] = "Split <,(( and other emote Tags";
L["If a ((,< atc is used, a split take care of the correct emote on the next line."] = true;

L.about = "About"
L.clickCopy = "Click and press Ctrl-C to copy"
L.title = "Title"
L.notes = "Notes"
L.author = "Author"
L.license = "License"
L.email = "Email"
L.website = "Website"
L.donate = "Donate"
L.version = "Version"
L.enableDesc = "Activate/deactivate the addon."
L.openOptionsFrameName = "Open options frame"
L.openOptionsFrameDesc = "Click to bring up the options frame."
L.bitcoinAddress = "Bitcoin address"
L.addonWarning = "|cffFF0000Attention: %s is not compatible with UnlimitedChatMessage. Please disable %s for UCM to work properly."
