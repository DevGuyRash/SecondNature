-- The game's Mod Options for the Data suites, and the file reader it is read with.
--   P.reader(game)    getFileReader as the game's BufferedReader gives it: a line ends at \n, \r or \r\n and the ending is not part of it
--   P.install(game)   PZAPI.ModOptions: the installed game's own client/PZAPI/ModOptions.lua when the suite was given the game's
--                     media folder (as an argument, or by KahluaCheck's loadUpstream), else a port of what its save and load do
--                     (the types, the save format with \r\n after each line, unknown lines kept apart and written back raw).
--                     Returns true for the game's own.
local P = {}

function P.reader(game)
    function getFileReader(name, createIfNull)
        if type(name) ~= "string" or name:find("..", 1, true) then return nil end
        if game.files[name] == nil then
            if not createIfNull then return nil end
            game.files[name] = ""
        end
        local text, position = game.files[name], 1
        return {
            readLine = function()
                if position > #text then return nil end
                local stop = text:find("[\r\n]", position)
                local line = text:sub(position, (stop or #text + 1) - 1)
                if not stop then position = #text + 1
                elseif text:sub(stop, stop) == "\r" and text:sub(stop + 1, stop + 1) == "\n" then position = stop + 2
                else position = stop + 1 end
                return line
            end,
            close = function() end,
        }
    end
end

local function stockPath()
    local media = arg and arg[1]
    return media and (media .. "/lua/client/PZAPI/ModOptions.lua")
end

function P.install(game)
    P.reader(game)
    luautils = luautils or {}
    -- luautils.split of the game (shared/luautils.lua): the parts between separators, empty ones dropped.
    function luautils.split(inputstr, sep)
        sep = sep or "%s"
        local t, i = {}, 1
        for str in string.gmatch(inputstr, "([^" .. sep .. "]+)") do t[i] = str; i = i + 1 end
        return t
    end
    function getText(text) return text end
    game.files["ModOptions.ini"] = game.files["ModOptions.ini"] or ""
    PZAPI = nil
    package.loaded["PZAPI/ModOptions"] = true
    if loadUpstream then
        loadUpstream("client/PZAPI/ModOptions.lua")
        return true
    end
    local path = stockPath()
    if path and io then
        local chunk = assert(loadfile(path))
        chunk()
        return true
    end
    -- The same observable behaviour, for a run without the game's folder.
    PZAPI = { ModOptions = { Data = {}, Dict = {}, OtherOptions = {} } }
    local Options = {}
    PZAPI.ModOptions.Options = Options
    Options.__index = Options
    local function add(self, kind, id, name, fields)
        local option = fields
        option.type, option.id, option.name, option.isEnabled = kind, id, name, true
        option.getValue = function(me) return me[kind == "combobox" and "selected" or kind == "keybind" and "key" or "value"] end
        option.setValue = function(me, v) me[kind == "combobox" and "selected" or kind == "keybind" and "key" or "value"] = v end
        table.insert(self.data, option)
        self.dict[id] = option
        return option
    end
    function Options:apply() end
    function Options:getOption(id) return self.dict[id] end
    function Options:addTitle(name) table.insert(self.data, { type = "title", name = name }) end
    function Options:addDescription(text) table.insert(self.data, { type = "description", text = getText(text) }) end
    function Options:addTickBox(id, name, value, tip) return add(self, "tickbox", id, name, { value = value, tooltip = tip }) end
    function Options:addTextEntry(id, name, value, tip) return add(self, "textentry", id, name, { value = value, tooltip = tip }) end
    function Options:addSlider(id, name, min, max, step, value, tip)
        return add(self, "slider", id, name, { min = min, max = max, step = step, value = value, tooltip = tip })
    end
    function Options:addKeyBind(id, name, key, tip) return add(self, "keybind", id, name, { key = key, defaultkey = key, tooltip = tip }) end
    function Options:addButton(id, name, tip, fn)
        local option = { type = "button", id = id, name = name, tooltip = tip, onclick = fn, isEnabled = true }
        table.insert(self.data, option)
        self.dict[id] = option
        return option
    end
    function Options:addComboBox(id, name, tip)
        local option = add(self, "combobox", id, name, { values = {}, selected = 1, tooltip = tip })
        option.addItem = function(me, text, selected)
            table.insert(me.values, getText(text))
            if selected then me.selected = #me.values end
        end
        return option
    end
    function PZAPI.ModOptions:create(id, name)
        local o = setmetatable({ data = {}, dict = {}, modOptionsID = id, name = name or id }, Options)
        table.insert(self.Data, o)
        self.Dict[id] = o
        return o
    end
    function PZAPI.ModOptions:getOptions(id) return self.Dict[id] end
    function PZAPI.ModOptions:save()
        local out = getFileWriter("ModOptions.ini", true, false)
        for _, options in ipairs(self.Data) do
            for _, option in ipairs(options.data) do
                if option.getValue ~= nil then
                    local data = option.type .. "|" .. options.modOptionsID .. "|" .. option.id .. "|"
                    if option.type == "combobox" then data = data .. tostring(option.selected)
                    elseif option.type == "keybind" then data = data .. tostring(tonumber(option.key))
                    else data = data .. tostring(option.value) end
                    out:write(data .. "\r\n")
                end
            end
        end
        for _, line in ipairs(self.OtherOptions) do out:write(line) end
        out:close()
    end
    function PZAPI.ModOptions:load()
        local toBool = { ["true"] = true, ["false"] = false }
        self.OtherOptions = {}
        local file = getFileReader("ModOptions.ini", true)
        while true do
            local line = file:readLine()
            if line == nil then file:close() break end
            local t = luautils.split(line, "|")
            local page = self.Dict[t[2]]
            local option = page and page.dict[t[3]]
            if option then
                if t[1] == "tickbox" and toBool[t[4]] ~= nil then option.value = toBool[t[4]]
                elseif t[1] == "slider" and tonumber(t[4]) then option.value = tonumber(t[4])
                elseif t[1] == "textentry" and t[4] ~= "" then option.value = t[4]
                elseif t[1] == "combobox" and tonumber(t[4]) then option.selected = tonumber(t[4])
                elseif t[1] == "keybind" and tonumber(t[4]) then option.key = tonumber(t[4]) end
            else
                table.insert(self.OtherOptions, line)
            end
        end
    end
    return false
end

return P
