local _, ns = ...

local function Help()
    ns.Print("/nnhome help [команда] - справка сервера. Например, /nnhome help bind показывает флаги входа.")
    ns.Print("/nnhome list - свои дома и профили. /nnhome create <профиль> [карта] - создать дом. Карта по умолчанию 2783. RBAC 3103.")
    ns.Print("/nnhome enter <ID дома> - войти в свой дом из list до регистрации адреса. /nnhome leave - выйти.")
    ns.Print("/nnhome info - данные сервера. /nnhome status - проверка клиента. /nnhome editor - расстановка декора.")
    ns.Print("На 5001 установите оболочку через .gobject add <entry>. /nnhome unwmo [ID дома] снимает её. Без ID - в текущем доме.")
    ns.Print("Место появления внутри дома на 5001 - .rps home setentry. Сброс - .rps home setentry reset. RBAC 3110.")
    ns.Print("/nngmhome - управление адресами. Выйдите из дома и создайте адрес через .rps home draft <ID дома> <название>. RBAC 3105.")
    ns.Print("Для второго адреса на том же образце в режиме квартир выберите «Условия» -> «Ещё адрес» и укажите другое название.")
    ns.Print("ID адреса берите из .rps home routes. Для .rps home bind нужен GUID постоянного спавна двери или НИП. RBAC 3104.")
    if ns.CommandDefinitions.Find("rps home grant") then
        ns.Print("Для жетонов нужен GUID персонажа в сети. Условия и формат команды - /nnhome help grant. RBAC 3108.")
    end
end

-- The public State.lua may run after this load-on-demand extension.
ns.Properties = ns.Properties or {}
function ns.Properties.StaffHomeCommand(input)
    if input == "editor" then return ns.Properties.OpenPilotEditor() end
    local action, args = input, {}
    local topic = input:match("^help%s+(%a+)$")
    if topic and ns.CommandDefinitions.Find("rps home " .. topic) then
        action, args = "help", { topic }
    elseif input ~= "help" and input ~= "info" and input ~= "list" and input ~= "leave" and input ~= "unwmo" then
        local verb, id = input:match("^(%a+)%s+([1-9]%d*)$")
        local profile, map = input:match("^create%s+([1-9]%d*)%s*(%d*)$")
        if (verb == "enter" or verb == "unwmo") and #id <= 20 then
            action, args = verb, { id }
        elseif profile and profile ~= "7" and tonumber(profile) <= 63
            and (map == "" or map == "2783" or map == "5001") then
            action, args = "create", { profile, map }
        else
            local name = input:match("^(%a+)")
            local definition = name and ns.CommandDefinitions.Find("rps home " .. name)
            if not definition then return Help() end
            ns.Print(definition.syntax)
            ns.Print(definition.description)
            return
        end
    end
    local command = ns.CommandDefinitions.Format("rps home " .. action, args)
    if not command then return ns.PrintError("Команда дома недоступна.") end
    ns.RunGmCommand(command)
end
