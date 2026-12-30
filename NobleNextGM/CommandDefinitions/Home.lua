local _, ns = ...

local unit = { name = "unitId", type = "string", required = true }
local kind = { name = "kind", type = "choice", choices = { "go", "npc" }, required = true }
local spawn = { name = "spawnId", type = "spawnId", required = true }
local page = { name = "page", type = "number", required = false }
local item = { name = "itemId", type = "number", required = true }
local guest = { name = "characterGuid", type = "guid", required = true }
local personalMode = " Если включён режим ГМ, введите .gm off. RBAC 3067."
local collectionRules = " Войдите в дом персонажем-владельцем." .. personalMode

local topics = {}
local definitions = {
    {
        path = "rps home help", syntax = ".rps home help [команда]",
        description = "Справка по доступным командам или одной команде. Список своих домов - list, адресов - routes. Управление адресами - /nngmhome. RBAC 3103.",
        args = { { name = "command", type = "choice", choices = topics, required = false } },
        examples = { ".rps home help", ".rps home help enter", ".rps home help bind", ".rps home help grant" },
        destructive = false, console = false, responseMode = "system",
    },
    {
        path = "rps home create", syntax = ".rps home create <профиль района> [2783 или 5001]",
        description = "Создать дом в открытом мире вне боя и транспорта. Нужен свободный профиль района Battle.net. Карта по умолчанию 2783. На 5001 установите оболочку через .gobject add <entry>. ID дома покажет list. RBAC 3103.",
        args = {
            { name = "profileId", type = "number", required = true },
            { name = "mapId", type = "choice", choices = { "2783", "5001" }, required = false },
        },
        examples = { ".rps home create 1 2783", ".rps home create 2 5001" },
        destructive = "db", console = false, responseMode = "system",
    },
    {
        path = "rps home list", syntax = ".rps home list",
        description = "Показать ID дома, профиль района и карту. Берите первый номер для enter, draft и unwmo. Адреса после регистрации смотрите через routes. RBAC 3103.",
        args = {}, destructive = false, console = false, responseMode = "system",
    },
    {
        path = "rps home enter", syntax = ".rps home enter <ID дома>",
        description = "Войти в свой дом из list до регистрации через draft. Дом должен принадлежать этому персонажу и его Battle.net. Войдите из открытого мира вне боя и транспорта. После регистрации используйте назначенный вход. RBAC 3103.",
        args = { { name = "propertyId", type = "string", required = true } },
        destructive = false, console = false, responseMode = "system",
    },
    {
        path = "rps home info", syntax = ".rps home info",
        description = "Внутри дома проверить его ID, профиль, карту, экземпляр и число комнат и предметов. Клиентские данные показывает /nnhome status. RBAC 3103.",
        args = {}, destructive = false, console = false, responseMode = "system",
    },
    {
        path = "rps home stock", syntax = ".rps home stock [страница]",
        description = "Показать декор на личном складе Battle.net. Страницы начинаются с 1. Для установки через .rps home place скопируйте ID вещи из списка." .. collectionRules,
        args = { page }, examples = { ".rps home stock", ".rps home stock 2" },
        destructive = false, console = false, responseMode = "system",
    },
    {
        path = "rps home items", syntax = ".rps home items [страница]",
        description = "Показать вещи, размещённые в текущем доме. Страницы начинаются с 1. Для возврата через .rps home return скопируйте ID вещи из списка." .. collectionRules,
        args = { page }, examples = { ".rps home items", ".rps home items 2" },
        destructive = false, console = false, responseMode = "system",
    },
    {
        path = "rps home place", syntax = ".rps home place <itemId>",
        description = "Поставить декор у ног персонажа. Укажите ID вещи из .rps home stock." .. collectionRules,
        args = { item }, examples = {},
        destructive = "db", console = false, responseMode = "system",
    },
    {
        path = "rps home return", syntax = ".rps home return <itemId>",
        description = "Вернуть декор из дома на личный склад Battle.net. Укажите ID вещи из .rps home items." .. collectionRules,
        args = { item }, examples = {},
        destructive = "db", console = false, responseMode = "system",
    },
    {
        path = "rps home allowmove", syntax = ".rps home allowmove <itemId> <GUID персонажа> [минуты]",
        description = "Разрешить гостю перемещать одну вещь из .rps home items на срок от 1 до 10080 минут, по умолчанию 60. Разрешение не даёт ключа от дома или права снять вещь." .. collectionRules,
        args = { item, guest, { name = "minutes", type = "number", required = false, default = 60 } },
        examples = {}, destructive = "db", console = false, responseMode = "system",
    },
    {
        path = "rps home denymove", syntax = ".rps home denymove <itemId> <GUID персонажа>",
        description = "Отозвать разрешение на перемещение одной вещи. Укажите ID вещи из .rps home items и числовой GUID гостя. Доступ гостя в дом сохранится." .. collectionRules,
        args = { item, guest }, examples = {},
        destructive = "db", console = false, responseMode = "system",
    },
    {
        path = "rps home moves", syntax = ".rps home moves [страница]",
        description = "Владелец видит выданные в этом доме разрешения, гость - доступные ему вещи. Страницы начинаются с 1." .. personalMode,
        args = { page }, examples = { ".rps home moves", ".rps home moves 2" },
        destructive = false, console = false, responseMode = "system",
    },
    {
        path = "rps home move", syntax = ".rps home move <itemId>",
        description = "В гостях переместить к своим ногам вещь с действующим разрешением владельца. Возьмите ID вещи из .rps home moves." .. personalMode,
        args = { item }, examples = {},
        destructive = "db", console = false, responseMode = "system",
    },
    {
        path = "rps home edit", syntax = ".rps home edit [requestId]",
        description = "Запросить гостевой редактор для перемещения разрешённых вещей. Откройте /nnhouses и нажмите «Двигать декор». При ручном вводе номер запроса можно пропустить." .. personalMode,
        args = { { name = "requestId", type = "number", required = false } },
        examples = { ".rps home edit" }, destructive = false, console = false, responseMode = "system",
    },
    {
        path = "rps home leave", syntax = ".rps home leave",
        description = "Вернуться к точке входа. При включённом рынке домов требуется RBAC 3107, иначе 3103.",
        args = {}, destructive = false, console = false, responseMode = "system",
    },
    {
        path = "rps home setentry", syntax = ".rps home setentry [reset]",
        description = "Внутри своего дома на 5001 сохранить место и направление появления. reset возвращает стандартную точку. Наружную дверь назначает bind. RBAC 3110.",
        args = { { name = "reset", type = "choice", choices = { "reset" }, required = false } },
        examples = { ".rps home setentry", ".rps home setentry reset" },
        destructive = "db", console = false, responseMode = "system",
    },
    {
        path = "rps home unwmo", syntax = ".rps home unwmo [ID дома]",
        description = "Снять оболочку WMO своего дома на 5001 до регистрации адреса. Декор останется. Укажите ID дома из list или пропустите его для текущего дома. RBAC 3103.",
        args = { { name = "propertyId", type = "string", required = false } },
        destructive = "db", console = false, responseMode = "system",
    },
    {
        path = "rps home routes", syntax = ".rps home routes [ID адреса или 0] [страница]",
        description = "Показать зарегистрированные адреса и входы. Без ID или с 0 - все адреса по 20 строк, начиная со страницы 1. Создать адрес из дома можно через draft. RBAC 3104.",
        args = {
            { name = "unitId", type = "string", required = false },
            { name = "page", type = "number", required = false },
        },
        examples = { ".rps home routes 0 2", ".rps home routes 7" },
        destructive = false, console = false, responseMode = "system",
    },
    {
        path = "rps home bind", syntax = ".rps home bind <ID адреса> <go или npc> <GUID спавна> <флаги> [порядок]",
        description = "Адрес из routes. Подойдите на 20 м к объекту go или НИП npc. Укажите GUID постоянного спавна. Сложите флаги - вход 1, осмотр 2, покупка 4, продление 8, выкуп 16. Все действия 31. Порядок 0-65535. RBAC 3104.",
        args = { unit, kind, spawn,
            { name = "flags", type = "number", required = true },
            { name = "sort", type = "number", required = false },
        },
        examples = { ".rps home bind 7 go 12345 31", ".rps home bind 7 npc 67890 28 2" },
        destructive = "db", console = false, responseMode = "system",
    },
    {
        path = "rps home unbind", syntax = ".rps home unbind <ID адреса> <go или npc> <GUID спавна>",
        description = "Снять одну привязку. Возьмите ID адреса, тип и GUID спавна из routes. Перед снятием последнего входа назначьте замену или закройте адрес. RBAC 3104.",
        args = { unit, kind, spawn }, examples = { ".rps home unbind 7 go 12345" },
        destructive = "db", console = false, responseMode = "system",
    },
    {
        path = "rps home draft", syntax = ".rps home draft <ID дома> <название адреса>",
        description = "Выйдите из своего дома-образца из list. Создайте закрытый адрес. Для bind нужен полученный ID адреса из routes. В режиме квартир один образец подходит для нескольких адресов с разными названиями. RBAC 3105.",
        args = {
            { name = "templateId", type = "string", required = true },
            { name = "name", type = "string", required = true },
        },
        examples = { ".rps home draft 7 Золотая чайка" },
        destructive = "db", console = false, responseMode = "system",
    },
    {
        path = "rps home open", syntax = ".rps home open <ID адреса>",
        description = "Открыть адрес из routes как общий зал без продажи. Сначала назначьте через bind доступный вход с флагом 1. RBAC 3105.",
        args = { unit }, examples = { ".rps home open 7" },
        destructive = "db", console = false, responseMode = "system",
    },
    {
        path = "rps home close", syntax = ".rps home close <ID адреса> [confirm]",
        description = "Сверьте ID адреса через routes. Без confirm команда показывает предупреждение. С confirm закрывает адрес, снимает предложение и отзывает ключи. Адрес с владельцем закрыть нельзя. RBAC 3105.",
        args = { unit, { name = "confirmation", type = "choice", choices = { "confirm" }, required = false } },
        examples = { ".rps home close 7", ".rps home close 7 confirm" },
        destructive = "db", console = false, responseMode = "system",
    },
    {
        path = "rps home offer", syntax = ".rps home offer <ID адреса> <цена> <продление> <выкуп> [дней] [предел] [льгота]",
        description = "Продажа с содержанием. Нужны флаги 1, 4, 8 и 16. Суммы в жетонах. Цена минус выкуп должна покрывать продление. Срок в днях 1-365, предел предоплаты больше срока и до 3650, льгота короче срока. RBAC 3105.",
        args = { unit,
            { name = "price", type = "number", required = true },
            { name = "rent", type = "number", required = true },
            { name = "refund", type = "number", required = true },
            { name = "days", type = "number", required = false },
            { name = "maxDays", type = "number", required = false },
            { name = "graceDays", type = "number", required = false },
        },
        examples = { ".rps home offer 7 15 1 8 14 28 7" },
        destructive = "db", console = false, responseMode = "system",
    },
    {
        path = "rps home flat", syntax = ".rps home flat <ID адреса> <цена>",
        description = "Выставить бессрочную квартиру за разовый платёж в жетонах. Цена больше нуля. Нужны флаги входа 1 и покупки 4. Продления и выкупа нет. RBAC 3105.",
        args = { unit, { name = "price", type = "number", required = true } },
        examples = { ".rps home flat 7 15" },
        destructive = "db", console = false, responseMode = "system",
    },
    {
        path = "rps home starter", syntax = ".rps home starter <ID адреса>",
        description = "Предложить бесплатную стартовую квартиру. Одна на учётную запись Battle.net. Нужны флаги входа 1 и покупки 4. RBAC 3105.",
        args = { unit }, examples = { ".rps home starter 7" },
        destructive = "db", console = false, responseMode = "system",
    },
    {
        path = "rps home grant", syntax = ".rps home grant <GUID персонажа> <количество> <ID события>",
        description = "Начислить жетоны персонажу в сети на другом Battle.net. Нужны его GUID, сумма в пределах недельного лимита и ID события (1-64 знака, латиница, цифры, дефис, подчёркивание). Раз за событие на Battle.net. При повторе сохраните ID. RBAC 3108.",
        args = {
            { name = "characterGuid", type = "guid", required = true },
            { name = "amount", type = "number", required = true },
            { name = "eventId", type = "string", required = true },
        },
        requiredLevel = 3, executable = false, destructive = "db", console = false, responseMode = "system",
    },
}

for _, definition in ipairs(definitions) do
    topics[#topics + 1] = definition.path:match("%S+$")
end
ns.CommandDefinitions.RegisterMany(definitions)
