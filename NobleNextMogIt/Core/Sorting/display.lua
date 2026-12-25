local MogIt,mog = ...;
local L = mog.L;

local function dropdownTier1(self)
	mog:SortList("display");
end

local function displayIDSort(a, b)
	if a.visual and b.visual then return a.visual < b.visual end
	local first = a.visual or mog:GetData("item", a[1], "display") or 0
	local second = b.visual or mog:GetData("item", b[1], "display") or 0
	return first > second
end

mog:CreateSort("display",{
	label = L["Display ID"],
	Dropdown = function(dropdown,module,tier)
		local info = UIDropDownMenu_CreateInfo();
		info.text = L["Display ID"];
		info.value = "display";
		info.func = dropdownTier1;
		info.checked = mog.sorting.active == "display";
		dropdown:AddButton(info,tier);
	end,
	Sort = function(args)
		table.sort(mog.list, displayIDSort);
	end,
});

-- Each card can contain multiple sources. Order variants first, then order
-- cards by their leading item. Resolve IDs once, outside the comparisons.
local function itemOrder(key, label, ascending)
	mog:CreateSort(key, {
		label = label,
		Dropdown = function(dropdown, module, tier)
			local info = UIDropDownMenu_CreateInfo()
			info.text, info.value = label, key
			info.checked = mog.sorting.active == key
			info.func = function() mog:SortList(key) end
			dropdown:AddButton(info, tier)
		end,
		Sort = function()
			local ids, variants = {}, {}
			local function before(a, b)
				if ids[a] == ids[b] then
					if variants[a] == variants[b] then return a < b end
					return variants[a] < variants[b]
				end
				if ascending then return ids[a] < ids[b] end
				return ids[a] > ids[b]
			end
			for _, row in ipairs(mog.list) do
				for _, id in ipairs(row) do
					local item = row.itemIDs and row.itemIDs[id]
					local variant = row.variants and row.variants[id]
					if not item then
						local source = C_TransmogCollection.GetSourceInfo(id)
						item = source and source.itemID
						variant = source and source.itemModID
					end
					ids[id], variants[id] = item or 0, variant or 0
				end
				table.sort(row, before)
			end
			table.sort(mog.list, function(a,b) return before(a[1], b[1]) end)
		end,
	})
end
itemOrder("itemDesc", "ID предмета по убыванию", false)
itemOrder("itemAsc", "ID предмета по возрастанию", true)
