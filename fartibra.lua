


local e_1 = getgenv and getgenv() or _G
local e_2 = [=[


local e_5 = getgenv and getgenv() or _G
local e_6 = {}
e_5.LIBRA_TOKEN_ROCHESS = e_6
local function e_7() return e_5.LIBRA_TOKEN_ROCHESS ~= e_6 end


local e_8 = game:GetService("Players")
local e_9 = game:GetService("ReplicatedStorage")
local e_10 = game:GetService("HttpService")
local e_11 = game:GetService("TeleportService")
local e_12 = game:GetService("GuiService")
local e_13 = game:GetService("VirtualUser")
local e_14 = game:GetService("TweenService")
local e_15 = game:GetService("UserInputService")
local e_16
pcall(function() e_16 = game:GetService("VirtualInputManager") end)
local e_17 = e_8.LocalPlayer


local function e_18(e_19, e_20)
    if type(e_19) ~= "table" then return nil end
    local e_21 = rawget(e_19, e_20)
    return type(e_21) == "function" and e_21 or nil
end

local function e_22()
    local e_23 = {}
    local function e_24(e_25)
        if type(e_25) == "function" then table.insert(e_23, e_25) end
    end
    e_24(e_18(e_5, "request"))
    e_24(e_18(e_5, "http_request"))
    e_24(e_18(_G, "request"))
    e_24(e_18(_G, "http_request"))

    local e_26 = (type(e_5) == "table" and rawget(e_5, "syn")) or rawget(_G, "syn")
    local e_27 = (type(e_5) == "table" and rawget(e_5, "http")) or rawget(_G, "http")
    local e_28 = (type(e_5) == "table" and rawget(e_5, "fluxus")) or rawget(_G, "fluxus")
    local e_29 = (type(e_5) == "table" and rawget(e_5, "krnl")) or rawget(_G, "krnl")
    e_24(e_18(e_26, "request"))
    e_24(e_18(e_27, "request"))
    e_24(e_18(e_28, "request"))
    e_24(e_18(e_29, "request"))

    return e_23[1]
end

local e_30 = e_22()

local e_31 = e_9:WaitForChild("Chess", 30)
local e_32 = e_9:WaitForChild("ChessClient", 30)


local e_33 = {
    ConfigVersion = 4,
    Mode = "Legit", Delay = 0.1,
    
    AutoMove = true, Think = 5.0, Depth = 18, Book = true, AutoQueen = true,
    EngineBot = "Stockfish", StrengthElo = 2800,
    PlayStyle = "Magnus", Guardian = true,
    
    HumanDelay = true, Humanize = 0, MinThink = 0.8, MaxThink = 12, Panic = true, PanicSec = 10,
    
    BestArrow = false, MultiArrow = true, MultiArrowCount = 5,
    ThreatArrow = false, EvalBar = false, EvalIndicator = true, Everywhere = false,
    
    AutoQueue = false, TC = "3+2", AutoRematch = false, AutoChallenge = false, SmartDraw = false, DrawAt = 3,
    ReviewTime = 0.15,
    
    AutoSolve = false, AutoNext = false, AutoSprint = false, PuzzleDelay = 2.5, PuzzleThink = 1.5,
    
    BotFarm = false, BotId = "pebble", BotColor = "White", FarmWait = 4,
    
    AutoCrate = false, Crate = "board",
    
    StaffDetect = true, StaffLeave = false, StatsHUD = false, AntiAFK = true, Notifs = true,
    
    RememberSettings = false, AutoReexec = false,
}
local e_34 = {
    Legit = { Delay = 0.1, HumanDelay = true, Humanize = 15, MinThink = 0.8, MaxThink = 12, Think = 1.0,
        PuzzleDelay = 2.5, DrawAt = 3, StaffLeave = false, FarmWait = 4 },
    Blatant = { Delay = 0, HumanDelay = false, Humanize = 0, MinThink = 0, MaxThink = 12, Think = 1.5,
        PuzzleDelay = 0, DrawAt = 1.5, StaffLeave = true, FarmWait = 0.5 },
}
local e_35 = false
local e_36 = {}
local function e_37(e_38) table.insert(e_36, e_38) end
local function e_39()
    if e_35 then return end
    e_35 = true
    for e_40, e_38 in ipairs(e_36) do pcall(e_38) end
end

task.spawn(function()
    while not e_35 do
        task.wait(0.5)
        if e_7() then e_39() end
    end
end)

local e_41 = ""
local e_42 = e_5.LIBRA_SRC_ROCHESS
if type(e_42) ~= "string" then e_42 = nil end
local e_43 = "libra_hub_130878180532794.json"
local e_44 = "libra_reexec_130878180532794.txt"
do
    if readfile and isfile and isfile(e_43) then
        local e_45, e_46 = pcall(function() return e_10:JSONDecode(readfile(e_43)) end)
        if e_45 and type(e_46) == "table" and e_46.RememberSettings == true and tonumber(e_46.ConfigVersion or 0) >= 4 then
            for e_47, e_48 in pairs(e_46) do
                if e_33[e_47] ~= nil and type(e_33[e_47]) == type(e_48) then e_33[e_47] = e_48 end
            end
        end
    end
    if readfile and isfile and isfile(e_44) then
        local e_45, e_48 = pcall(readfile, e_44)
        if e_45 and e_48 == "1" then e_33.AutoReexec = true end
    end
end

local e_49, e_50, e_51 = {}, {}, {}
local e_52
pcall(function() e_52 = (gethui and gethui()) or game:GetService("CoreGui") end)
e_52 = e_52 or e_17:WaitForChild("PlayerGui")
local e_53
local function e_54(e_55, e_56, e_47) if e_33.Notifs and e_53 then e_53(e_55, e_56, e_47) end end
local function e_57(e_58) return math.max(e_58 or 0.05, e_33.Delay) end
local function e_59() return e_33.Mode == "Legit" end
local function e_60(e_61, e_62) return e_61 + math.random() * (e_62 - e_61) end


local e_63 = { "1+0", "1+1", "2+1", "3+0", "3+2", "5+0", "10+0", "15+10", "30+0" }
local e_64 = {
    { "pebble", "Pebble 250" }, { "milo", "Milo 400" }, { "poppy", "Poppy 500" }, { "clara", "Clara 600" },
    { "benny", "Benny 700" }, { "jasper", "Jasper 800" }, { "ivy", "Ivy 900" }, { "nova", "Nova 1000" },
    { "felix", "Felix 1100" }, { "atlas", "Atlas 1200" }, { "vega", "Vega 1400" }, { "marco", "Marco 1500" },
    { "orion", "Orion 1600" }, { "sable", "Sable 1700" }, { "titan", "Titan 1800" }, { "hector", "Hector 1900" },
    { "maximus", "Maximus 2000" }, { "zenith", "Zenith 2100" }, { "apex", "Apex 2200" }, { "vortex", "Vortex 2800" },
}
local e_65 = {
    "castling", "enpassant", "promotion", "escape", "draws", "values", "fork", "pin", "skewer", "discovered",
    "hanging", "deflection", "doublecheck", "tactics_test", "backrank", "smothered", "ladder", "queenmate",
    "rookmate", "scholars", "anastasia", "arabian", "matein2", "principles", "italian", "queensgambit", "london",
    "sicilian", "carokann", "stopscholar", "passedpawn", "kingpawn", "opposition", "rookending",
    "rook", "bishop", "queen", "king", "knight", "pawn", "capture", "check", "mate",
}
local e_66 = {
    { "christmas", "Christmas" }, { "board", "Boards" }, { "background", "Backgrounds" }, { "pieces", "Piece Colours" },
    { "design", "Piece Designs" }, { "accessory", "Accessories" }, { "effect", "Effects" },
}
local e_67 = 10
local e_68 = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
local e_69 = { [8839297805] = true, [573649346] = true, [9802464822] = true }
local e_70 = { q = 5, r = 4, b = 3, n = 2 }


local e_71 = {}
local function e_72()
    if e_71.Action and e_71.Action.Parent then return true end
    local e_73 = e_31 and e_31:GetAttribute("BuildId")
    if type(e_73) ~= "string" then return false end
    local e_74 = string.split(e_73, ":")
    local e_75 = e_31:FindFirstChild(e_74[1] or "")
    if not e_75 then return false end
    e_71.Action = e_75:FindFirstChild(e_74[2] or "")
    e_71.Event = e_75:FindFirstChild(e_74[3] or "")
    e_71.Request = e_75:FindFirstChild(e_74[4] or "")
    return e_71.Action ~= nil
end
do
    local e_55 = os.clock()
    while not e_72() and os.clock() - e_55 < 15 do task.wait(0.25) end
end


local function e_76(e_77)
    if not e_77 then return nil end
    local e_78, e_79 = nil, false
    task.spawn(function()
        local e_45, e_80 = pcall(require, e_77)
        if e_45 then e_78 = e_80 end
        e_79 = true
    end)
    local e_55 = os.clock()
    while not e_79 and os.clock() - e_55 < 6 do task.wait(0.05) end
    return e_78
end
local function e_81(e_55, e_47) return type(rawget(e_55, e_47)) == "function" end
local function e_82(e_83)
    local e_84 = {}
    if type(getgc) ~= "function" then return e_84 end
    local e_45, e_85 = pcall(getgc, true)
    if not e_45 or type(e_85) ~= "table" then return e_84 end
    for e_40, e_48 in ipairs(e_85) do
        if type(e_48) == "table" then
            for e_86, e_87 in pairs(e_83) do
                if not e_84[e_86] then
                    local e_88, e_89 = pcall(e_87, e_48)
                    if e_88 and e_89 then e_84[e_86] = e_48 end
                end
            end
        end
    end
    return e_84
end

local e_90 = {}
do
    local e_91 = e_82({
        App = function(e_55) return e_81(e_55, "commitMove") and e_81(e_55, "startBotGame") and e_81(e_55, "send") end,
        Bot = function(e_55) return e_81(e_55, "analyse") and e_81(e_55, "bookMove") and e_81(e_55, "clearTT") end,
        Engine = function(e_55) return e_81(e_55, "algToIndex64") and e_81(e_55, "loadFen") and rawget(e_55, "START_FEN") ~= nil end,
    })
    e_90.App = e_91.App
    e_90.Bot = e_76(e_31 and e_31:FindFirstChild("Bot")) or e_91.Bot
    e_90.Engine = e_76(e_31 and e_31:FindFirstChild("Engine")) or e_91.Engine
    if not e_90.App and e_32 then
        local e_61 = e_76(e_32:FindFirstChild("App"))
        if type(e_61) == "table" then
            local e_55 = os.clock()
            while not (e_61.board or e_61.session) and os.clock() - e_55 < 4 do task.wait(0.1) end
            if e_61.board or e_61.session then e_90.App = e_61 end
        end
    end
    
    local e_92 = e_76(e_31 and e_31:FindFirstChild("Cosmetics"))
    if type(e_92) == "table" and type(e_92.CRATES) == "table" and #e_92.CRATES > 0 then
        local e_85 = {}
        for e_40, e_56 in ipairs(e_92.CRATES) do
            if type(e_56) == "table" and e_56.id then table.insert(e_85, { tostring(e_56.id), tostring(e_56.name or e_56.id) }) end
        end
        if #e_85 > 0 then e_66 = e_85 end
        e_67 = tonumber(e_92.CRATE_PRICE) or e_67
    end
    local e_93 = e_76(e_31 and e_31:FindFirstChild("Courses"))
    if type(e_93) == "table" then
        local e_94, e_85 = {}, {}
        for e_40, e_56 in ipairs(e_93) do
            for e_40, e_95 in ipairs(type(e_56) == "table" and e_56.lessons or {}) do
                if type(e_95) == "table" and e_95.id and not e_94[e_95.id] then e_94[e_95.id] = true table.insert(e_85, e_95.id) end
            end
        end
        for e_40, e_73 in ipairs(e_65) do if not e_94[e_73] then e_94[e_73] = true table.insert(e_85, e_73) end end
        e_65 = e_85
    end
    if e_90.Engine and type(e_90.Engine.START_FEN) == "string" then e_68 = e_90.Engine.START_FEN end
end
local function e_96() return e_90.App end


local function e_97(e_55)
    if type(e_55) ~= "table" or e_55.type == "admin" then return end
    local e_61 = e_96()
    if e_61 and e_61.send then pcall(e_61.send, e_55) return end
    if e_72() then pcall(e_71.Action.FireServer, e_71.Action, e_55) end
end
local function e_98(e_55)
    if type(e_55) ~= "table" or e_55.type == "admin" then return nil end
    local e_61 = e_96()
    if e_61 and e_61.request then
        local e_45, e_99 = pcall(e_61.request, e_55)
        return e_45 and e_99 or nil
    end
    if e_72() and e_71.Request then
        local e_45, e_99 = pcall(e_71.Request.InvokeServer, e_71.Request, e_55)
        return e_45 and e_99 or nil
    end
    return nil
end


local function e_100(e_101)
    if type(e_101) ~= "string" or #e_101 ~= 2 then return nil end
    local e_38, e_99 = string.byte(e_101, 1) - 96, string.byte(e_101, 2) - 48
    if e_38 < 1 or e_38 > 8 or e_99 < 1 or e_99 > 8 then return nil end
    return (e_99 - 1) * 8 + e_38
end
local function e_102(e_103, e_104, e_55, e_105)
    local e_106 = e_90.Bot
    if not e_106 or not e_106.analyse then return nil end
    local e_45, e_99 = pcall(e_106.analyse, e_103, e_104, e_55, e_105)
    return e_45 and type(e_99) == "table" and e_99 or nil
end


local function e_107(e_103, e_104, e_108, e_105, e_109, e_110)
    local e_111, e_112 = nil, -1
    e_108 = math.clamp(tonumber(e_108) or 0.5, 0.05, 10)
    e_105 = math.clamp(math.floor(tonumber(e_105) or 1), 1, 30)

    local e_113 = os.clock()
    local e_114 = e_59() and math.min(e_108, 0.28) or e_108
    local e_115 = 0
    while os.clock() - e_113 < e_108 do
        if e_109 and e_109() then return nil end
        local e_116 = e_108 - (os.clock() - e_113)
        if e_116 <= 0 then break end

        e_115 = e_115 + 1
        local e_117 = math.max(0.03, math.min(e_114, e_116))
        local e_78 = e_102(e_103, e_104, e_117, e_105)
        if e_78 then
            if e_78.terminal then
                e_78.source = e_78.source or "Libra Local"
                return e_78
            end
            local e_118 = type(e_78.best) == "string" and #e_78.best >= 4
            if e_118 and e_110 then
                e_118 = e_110[e_78.best] == true
            end
            if e_118 then
                local e_119 = tonumber(e_78.depth) or 0
                if not e_111 or e_119 >= e_112 then
                    e_111, e_112 = e_78, e_119
                end
                if e_78.mate or e_112 >= e_105 then break end
            end
        end

        if os.clock() - e_113 >= e_108 then break end
        task.wait()
        if e_109 and e_109() then return nil end
        
        e_114 = math.min(math.max(e_114, 0.12) * 1.2, math.max(0.12, e_108 * 0.5))
        if e_115 >= 40 then break end
    end

    if not e_111 and e_110 and not (e_109 and e_109()) then
        
        local e_120 = math.max(1, e_105 - 2)
        local e_121 = e_102(e_103, e_104, math.min(0.30, e_108), e_120)
        if e_121 and type(e_121.best) == "string" and e_110[e_121.best] then
            e_111 = e_121
        end
    end

    if e_111 then e_111.source = e_111.source or "Libra Local" end
    return e_111
end
local function e_122(e_99)
    if not e_99 then return 0 end
    if e_99.mate then return e_99.mate > 0 and 2000 or -2000 end
    return math.clamp(tonumber(e_99.score) or 0, -2000, 2000)
end

local e_123
local e_124 = 0
local e_125 = "Not requested yet"
local e_126 = 0
local e_531 = 0
local e_575 = 0
local function e_127(e_128, e_129)
    e_125 = tostring(e_128 or "No valid API result")
    local e_532 = tonumber(e_129) or 2
    if string.find(string.lower(e_125), "rate", 1, true) or string.find(e_125, "429", 1, true) then e_532 = math.max(e_532, 30) end
    if e_532 <= 0 then e_532 = 2 end
    e_126 = math.max(e_126, os.clock() + e_532)
    e_531 = math.max(e_531, e_126)
    if os.clock() - e_124 > 15 then
        e_124 = os.clock()
        e_54("Stockfish", e_125 .. ". Using Libra Local.", "Warning")
    end
end

local function e_130(e_131, e_103, e_105, e_109)
    if type(e_103) ~= "string" or e_103 == "" then
        e_127("A valid FEN was not supplied")
        return nil
    end
    if e_109 and e_109() then return nil end
    if os.clock() < e_126 then return nil end

    local e_532 = e_123(e_131)
    local e_533 = {}
    for e_534, e_535 in ipairs(e_532) do
        if type(e_535) == "string" then e_533[string.lower(e_535)] = e_535 end
    end
    local e_536 = e_103:match("%s([wb])%s") or "w"
    local e_537 = math.clamp(math.floor(tonumber(e_105) or 12), 1, 18)
    local e_538 = e_30 or e_22()
    local e_539 = nil
    local e_540 = nil

    if e_538 and os.clock() >= e_575 then
        local e_541, e_542 = pcall(function()
            local e_543 = e_10:JSONEncode({
                fen = e_103,
                depth = e_537,
                maxThinkingTime = 100,
                variants = 5,
            })
            return e_538({
                Url = "https://chess-api.com/v1",
                Method = "POST",
                Headers = { ["Content-Type"] = "application/json", ["Accept"] = "application/json" },
                Body = e_543,
                Timeout = 20,
            })
        end)
        if e_541 and e_542 then
            if type(e_542) == "string" then e_542 = { Body = e_542, StatusCode = 200 } end
            if type(e_542) == "table" then
                local e_543 = tonumber(e_542.StatusCode or e_542.Status or e_542.status)
                local e_544 = e_542.Body or e_542.body or e_542.ResponseBody or e_542.responseText
                if (not e_543 or (e_543 >= 200 and e_543 < 300)) and type(e_544) == "string" and e_544 ~= "" then
                    local e_545, e_546 = pcall(function() return e_10:JSONDecode(e_544) end)
                    if e_545 and type(e_546) == "table" then e_539 = e_546 end
                elseif e_543 == 429 then
                    e_540 = "Chess API rate limited"
                    e_575 = os.clock() + 10
                else
                    e_540 = "Chess API HTTP " .. tostring(e_543 or "failure")
                end
            end
        else
            e_540 = tostring(e_542 or "Chess API request failed")
        end
    elseif e_538 then
        e_540 = "Chess API rate cooldown active; using Stockfish Online fallback"
    else
        e_540 = "POST request adapter unavailable; using Stockfish Online fallback"
    end

    if e_109 and e_109() then return nil end
    if type(e_539) == "table" then
        e_575 = 0
        local e_541 = string.lower(tostring(e_539.type or "bestmove"))
        local e_542 = e_539.move or e_539.lan or e_539.bestmove or e_539.uci
        if type(e_542) == "table" then e_542 = e_542.uci or e_542.move or e_542.lan end
        if type(e_542) == "string" then
            e_542 = e_542:match("^%s*bestmove%s+(%S+)") or e_542:match("^%s*(%S+)")
        end
        local e_579 = tonumber(e_539.depth) or 0
        local e_580 = e_541 == "bestmove" or (e_541 == "move" and e_579 >= e_537)
        if e_580 and type(e_542) == "string" then
            e_542 = string.lower(e_542)
            local e_543 = e_533[e_542]
            if e_543 then
                local e_544 = tonumber(e_539.centipawns)
                local e_545 = tonumber(e_539.eval)
                local e_546 = e_544 or (e_545 and e_545 * 100) or 0
                local e_547 = tonumber(e_539.mate)
                local e_548 = e_536 == "w" and e_546 or -e_546
                local e_549 = e_547 and (e_536 == "w" and e_547 or -e_547) or nil
                local e_550, e_552 = {}, {}
                local e_551 = e_539.variants or e_539.pvs or e_539.lines or e_539.multiPv
                if type(e_551) == "table" then
                    for e_553, e_554 in ipairs(e_551) do
                        if e_553 > 5 then break end
                        if type(e_554) == "table" then
                            local e_555 = e_554.move or e_554.lan or e_554.bestmove or e_554.uci
                            if type(e_555) ~= "string" and type(e_554.moves) == "string" then
                                e_555 = e_554.moves:match("^(%S+)")
                            end
                            if type(e_555) ~= "string" and type(e_554.continuationArr) == "table" then
                                e_555 = e_554.continuationArr[1]
                            end
                            if type(e_555) == "string" then
                                e_555 = string.lower(e_555:match("^%s*bestmove%s+(%S+)") or e_555:match("^%s*(%S+)"))
                                local e_556 = tonumber(e_554.centipawns or e_554.cp)
                                local e_557 = tonumber(e_554.eval or e_554.evaluation)
                                local e_558 = e_556 or (e_557 and e_557 * 100) or nil
                                local e_559 = tonumber(e_554.mate)
                                local e_560 = e_559 and (e_536 == "w" and e_559 or -e_559) or nil
                                local e_561 = e_558 and (e_536 == "w" and e_558 or -e_558)
                                if not e_561 and e_560 then e_561 = (e_560 > 0 and 100000 or -100000) end
                                if e_533[e_555] and e_561 and not e_552[e_555] then
                                    e_552[e_555] = true
                                    table.insert(e_550, { move = e_555, score = e_561, cp = e_561, mate = e_560, depth = tonumber(e_554.depth) or tonumber(e_539.depth), pv = e_554.moves or e_554.pv or e_554.continuation })
                                end
                            end
                        end
                    end
                end
                if not e_552[e_542] then table.insert(e_550, { move = e_542, score = e_548, cp = e_548, mate = e_549, depth = tonumber(e_539.depth) }) end
                table.sort(e_550, function(e_553, e_554) return e_553.score > e_554.score end)
                e_126, e_531, e_125 = 0, 0, "OK · Chess API Stockfish 19 NNUE"
                return {
                    best = e_543,
                    score = e_548,
                    depth = tonumber(e_539.depth) or e_537,
                    mate = e_549,
                    terminal = e_539.terminal,
                    continuation = type(e_539.continuationArr) == "table" and table.concat(e_539.continuationArr, " ") or e_539.continuation,
                    lines = e_550,
                    provider = "Chess API",
                    source = "Stockfish 19 NNUE API",
                }
            else
                e_540 = "Chess API returned an illegal move"
            end
        else
            e_540 = "Chess API response was not a final best move at the requested depth"
        end
    end

    if e_538 and e_540 then e_531 = math.max(e_531, os.clock() + 5) end
    if e_109 and e_109() then return nil end
    local e_541 = math.clamp(e_537, 1, 15)
    local e_542 = "https://stockfish.online/api/s/v2.php?fen=" .. e_10:UrlEncode(e_103)
        .. "&depth=" .. tostring(e_541) .. "&mode=bestmove"
    local e_543 = nil
    if e_538 then
        local e_544, e_545 = pcall(e_538, {
            Url = e_542, Method = "GET", Headers = { ["Accept"] = "application/json" }, Timeout = 12,
        })
        if e_544 then e_543 = e_545 else e_540 = tostring(e_545) end
    else
        local e_544, e_545 = pcall(function() return game:HttpGet(e_542) end)
        if e_544 then e_543 = { Body = e_545, StatusCode = 200 } else e_540 = tostring(e_545) end
    end
    if e_109 and e_109() then return nil end
    if type(e_543) == "string" then e_543 = { Body = e_543, StatusCode = 200 } end
    if type(e_543) == "table" then
        local e_544 = tonumber(e_543.StatusCode or e_543.Status or e_543.status_code or e_543.status)
        if e_544 and (e_544 < 200 or e_544 >= 300) then
            e_540 = "Stockfish Online HTTP " .. tostring(e_544)
            if e_544 == 429 then e_127(e_540, 30) end
        else
            local e_545 = e_543.Body or e_543.body or e_543.ResponseBody or e_543.responseText
            local e_546
            if type(e_545) == "string" and e_545 ~= "" then
                local e_547, e_548 = pcall(function() return e_10:JSONDecode(e_545) end)
                if e_547 and type(e_548) == "table" then e_546 = e_548 else e_540 = "Stockfish Online invalid JSON" end
            elseif type(e_543.bestmove) == "string" then
                e_546 = e_543
            end
            if e_546 and type(e_546.bestmove) == "string" then
                local e_547 = e_546.bestmove:match("^%s*bestmove%s+(%S+)") or e_546.bestmove:match("^%s*(%S+)")
                e_547 = type(e_547) == "string" and string.lower(e_547) or ""
                local e_548 = e_533[e_547]
                if e_548 then
                    local e_549 = tonumber(e_546.evaluation)
                    local e_550 = e_549 and math.floor(e_549 * 100) or 0
                    local e_551 = tonumber(e_546.mate)
                    if e_536 == "b" then e_550 = -e_550 if e_551 then e_551 = -e_551 end end
                    e_126, e_531, e_125 = 0, 0, "OK · Stockfish Online"
                    return {
                        best = e_548, score = e_550,
                        depth = tonumber(e_546.depth) or e_541,
                        mate = e_551, terminal = e_546.terminal,
                        continuation = e_546.continuation,
                        provider = "Stockfish Online",
                        source = "Stockfish Online API",
                    }
                else
                    e_540 = "Stockfish Online returned an illegal move"
                end
            end
        end
    else
        e_540 = e_540 or "Stockfish Online returned an unsupported response"
    end

    e_127("Both Stockfish providers failed: " .. tostring(e_540 or "invalid response"), 3)
    return nil
end
local function e_154(e_99)
    if not e_99 then return "?" end
    if e_99.terminal == "checkmate" then return "#" end
    if e_99.mate then return (e_99.mate > 0 and "+M" or "-M") .. math.abs(e_99.mate) end
    return string.format("%+.1f", e_122(e_99) / 100)
end
local function e_155(e_156) return 50 + 50 * (2 / (1 + math.exp(-0.00368208 * e_156)) - 1) end

local function e_157(e_103)
    if type(e_103) ~= "string" then return "w" end
    return e_103:match("%s([wb])%s") or "w"
end


local function e_158(e_78, e_103)
    local e_156 = e_122(e_78)
    return e_157(e_103) == "b" and -e_156 or e_156
end

local function e_159(e_78, e_103)
    local e_160 = e_78 and tonumber(e_78.mate)
    if not e_160 then return nil end
    return e_157(e_103) == "b" and -e_160 or e_160
end

local function e_161(e_78, e_103)
    if not e_78 then return "Unavailable" end
    if e_78.terminal == "checkmate" then return "Checkmate" end
    local e_160 = e_159(e_78, e_103)
    if e_160 then
        return (e_160 > 0 and "White mates in " or "Black mates in ") .. tostring(math.abs(e_160))
    end
    return string.format("%+.2f", e_158(e_78, e_103) / 100)
end
local function e_162(e_131, e_163)
    local e_103, e_104
    local e_45, e_61, e_62 = pcall(function() return e_131:searchArgs() end)
    if e_45 then e_103, e_104 = e_61, e_62 or {} else e_103, e_104 = e_131.startFen, table.clone(e_131.ucis or {}) end
    if e_131.summonPly then return e_103, e_104 end
    if e_163 and e_163 < #e_104 then
        local e_55 = {}
        for e_164 = 1, e_163 do e_55[e_164] = e_104[e_164] end
        e_104 = e_55
    end
    return e_103, e_104
end
local function e_165(e_131)
    if type(e_131) ~= "table" or type(e_131.ucis) ~= "table" or not e_131.engine then return false end
    if e_131.fog or (e_131.vdef and e_131.vdef.duck) then return false end
    if e_131.variant ~= nil and e_131.variant ~= "chess960" then return false end
    return e_131.kind == "online" or e_131.kind == "bot" or e_131.kind == "puzzle" or e_131.kind == "rush"
        or e_131.kind == "watch" or e_131.kind == "analysis" or e_131.kind == "review"
end
e_123 = function(e_131)
    local e_166 = {}
    pcall(function()
        for e_40, e_80 in ipairs(e_131.engine:legalMoves()) do
            local e_167 = e_131.engine:moveToUci(e_80)
            if type(e_167) == "string" then table.insert(e_166, e_167) end
        end
    end)
    return e_166
end
local function e_168(e_131)
    local e_45, e_48 = pcall(function() return e_131:isMyTurn() end)
    return e_45 and e_48
end


local function e_169(e_131)
    if not e_131 or not e_131.engine or type(e_131.engine.getFen) ~= "function" then return nil end
    local e_45, e_103 = pcall(function() return e_131.engine:getFen() end)
    return e_45 and type(e_103) == "string" and e_103 or nil
end

local function e_170(e_171)
    local e_172 = e_90.Engine
    if e_172 and type(e_172.algToIndex64) == "function" then
        local e_45, e_21 = pcall(e_172.algToIndex64, e_171)
        if e_45 and type(e_21) == "number" then return e_21 end
    end
    return e_100(e_171)
end

local function e_173(e_131, e_174, e_175)
    local e_61 = e_96()
    if not e_61 or e_61.session ~= e_131 or e_131.over or type(e_174) ~= "string" then return false end
    if e_175 and e_169(e_131) ~= e_175 then return false end

    local e_176 = e_170(e_174:sub(1, 2))
    local e_177 = e_170(e_174:sub(3, 4))
    local e_178 = e_70[string.lower(e_174:sub(5, 5))] or 0
    if e_176 == nil or e_177 == nil then return false end

    local e_179, e_180 = pcall(function() return e_131:findMove(e_176, e_177, e_178) end)
    if not e_179 or not e_180 then return false end

    if e_131.viewPly ~= #e_131.ucis then
        e_131.viewPly = #e_131.ucis
        if type(e_61.render) == "function" then pcall(e_61.render, { animate = false }) end
    end
    if e_61.session ~= e_131 or e_131.over or (e_175 and e_169(e_131) ~= e_175) then return false end

    local e_532 = #e_131.ucis
    local e_533 = e_175 or e_169(e_131)
    local function e_534()
        local e_535 = os.clock() + 1.75
        repeat
            if e_61.session ~= e_131 or e_131.over then return false end
            if #e_131.ucis > e_532 then return true end
            local e_536 = e_169(e_131)
            if e_533 and e_536 and e_536 ~= e_533 then return true end
            task.wait(0.05)
        until os.clock() >= e_535
        return false
    end

    local e_181 = e_61.onBoardMove
    if type(e_181) == "function" then
        local e_182, e_78 = pcall(e_181, e_176, e_177, e_178, true)
        if not e_182 or e_78 == false then
            warnLog("App.onBoardMove rejected the move:", tostring(e_78))
            return false
        end
        if e_534() then return true end
        warnLog("App.onBoardMove returned without a confirmed position update")
        return false
    end

    local e_183 = e_61.board
    if e_183 and type(e_183.commit) == "function" then
        local e_182, e_78 = pcall(function() return e_183:commit(e_176, e_177, e_178, false) end)
        if not e_182 or e_78 == false then return false end
        if e_534() then return true end
        warnLog("Board commit returned without a confirmed position update")
        return false
    end
    return false
end


local e_184, e_185 = "uSAR_best", "uSAR_threat"
local e_186 = {}
local function e_187(e_86, e_176, e_177, e_188)
    local e_61 = e_96()
    local e_62 = e_61 and e_61.board
    if not e_62 then return end
    if e_176 and e_177 then
        e_186[e_86] = true
        pcall(function() e_62:setArrow(e_86, e_176, e_177, e_188, 0.22) end)
    elseif e_186[e_86] then
        e_186[e_86] = nil
        pcall(function() e_62:setArrow(e_86, nil) end)
    end
end
local function e_189(e_86, e_174, e_188)
    if type(e_174) ~= "string" then e_187(e_86, nil) return end
    e_187(e_86, e_100(e_174:sub(1, 2)), e_100(e_174:sub(3, 4)), e_188)
end

local e_532 = { lastDraw = 0, drawn = 0 }
do
    local e_533 = {
        Color3.fromRGB(90, 200, 120), Color3.fromRGB(80, 160, 255),
        Color3.fromRGB(245, 190, 70), Color3.fromRGB(190, 115, 245),
        Color3.fromRGB(65, 205, 210),
    }
    e_532.Draw = function(e_534, e_535, e_536, e_537)
        if not e_33.MultiArrow then
            for e_538 = 1, 5 do e_187("libra_mp_" .. tostring(e_538), nil) end
            e_532.drawn = 0
            return
        end
        if not e_535 and os.clock() - e_532.lastDraw < 0.18 then return end
        e_532.lastDraw = os.clock()
        local e_539 = {}
        local e_540 = {}
        local e_541 = string.lower(tostring(e_536 or ""))
        local e_542 = tonumber(e_537)
        local e_543 = e_541:match("^[a-h][1-8][a-h][1-8][qrbn]?$") ~= nil
        if e_543 then
            table.insert(e_539, { move = e_541, score = e_542 or 0, primary = true })
            e_540[e_541] = true
        end
        local e_544 = {}
        for e_545, e_546 in ipairs(type(e_534) == "table" and e_534 or {}) do
            local e_547 = type(e_546) == "table" and string.lower(tostring(e_546.move or e_546.best or "")) or ""
            local e_548 = tonumber(type(e_546) == "table" and (e_546.score or e_546.cp) or nil)
            if e_547:match("^[a-h][1-8][a-h][1-8][qrbn]?$") and e_548 and not e_540[e_547] then
                if not e_543 or (e_542 ~= nil and math.abs(e_548 - e_542) <= 70) then
                    e_540[e_547] = true
                    table.insert(e_544, { move = e_547, score = e_548, delta = e_542 and math.abs(e_548 - e_542) or 0 })
                end
            end
        end
        if not e_543 then
            table.sort(e_544, function(e_545, e_546) return e_545.score > e_546.score end)
            if e_544[1] then
                table.insert(e_539, { move = e_544[1].move, score = e_544[1].score, primary = true })
                table.remove(e_544, 1)
            end
        else
            table.sort(e_544, function(e_545, e_546)
                if e_545.delta == e_546.delta then return e_545.score > e_546.score end
                return e_545.delta < e_546.delta
            end)
        end
        local e_547 = math.clamp(math.floor(tonumber(e_33.MultiArrowCount) or 5), 2, 5)
        for e_545, e_546 in ipairs(e_544) do
            if #e_539 >= e_547 then break end
            table.insert(e_539, e_546)
        end
        for e_545, e_546 in ipairs(e_539) do
            e_189("libra_mp_" .. tostring(e_545), e_546.move, e_533[e_545])
        end
        for e_545 = #e_539 + 1, 5 do e_187("libra_mp_" .. tostring(e_545), nil) end
        e_532.drawn = #e_539
    end
end

local e_190, e_191, e_192, e_193
local function e_194()
    if e_190 then return end
    e_190 = Instance.new("ScreenGui")
    e_190.Name = "LibraRoChess_Eval"
    e_190.ResetOnSpawn = false
    e_190.IgnoreGuiInset = true
    e_190.DisplayOrder = 50
    e_190.Parent = e_52
    e_191 = Instance.new("Frame")
    e_191.BackgroundColor3 = Color3.fromRGB(40, 40, 44)
    e_191.BorderSizePixel = 0
    e_191.Size = UDim2.fromOffset(14, 300)
    e_191.Position = UDim2.new(0, 12, 0.5, -150)
    e_191.ClipsDescendants = true
    e_191.Parent = e_190
    Instance.new("UICorner", e_191).CornerRadius = UDim.new(0, 4)
    e_192 = Instance.new("Frame")
    e_192.BackgroundColor3 = Color3.fromRGB(235, 235, 235)
    e_192.BorderSizePixel = 0
    e_192.Size = UDim2.fromScale(1, 0.5)
    e_192.AnchorPoint = Vector2.new(0, 1)
    e_192.Position = UDim2.fromScale(0, 1)
    e_192.Parent = e_191
    e_193 = Instance.new("TextLabel")
    e_193.BackgroundTransparency = 1
    e_193.TextColor3 = Color3.fromRGB(255, 255, 255)
    e_193.TextStrokeTransparency = 0.4
    e_193.Font = Enum.Font.GothamBold
    e_193.TextSize = 12
    e_193.Size = UDim2.fromOffset(60, 16)
    e_193.Text = "0.0"
    e_193.Parent = e_190
end
local function e_195()
    if e_190 then e_190:Destroy() e_190, e_191, e_192, e_193 = nil, nil, nil, nil end
end
local e_196
local e_197
local function e_198(e_99, e_103)
    if not e_33.EvalBar then e_195() return end
    e_194()
    e_196 = e_99 or e_196
    e_197 = e_103 or e_197
    local e_61 = e_96()
    local e_62 = e_61 and e_61.board
    local e_199 = e_62 and e_62.flipped
    local e_200 = e_62 and e_62.frame
    if e_200 and e_200.AbsoluteSize.Y > 20 then
        local e_201 = Vector2.zero
        local e_202 = e_200:FindFirstAncestorOfClass("ScreenGui")
        if e_202 and not e_202.IgnoreGuiInset then e_201 = e_12:GetGuiInset() end
        local e_74, e_203 = e_200.AbsolutePosition + e_201, e_200.AbsoluteSize
        e_191.Position = UDim2.fromOffset(e_74.X - 20, e_74.Y)
        e_191.Size = UDim2.fromOffset(14, e_203.Y)
        e_193.Position = UDim2.fromOffset(e_74.X - 43, e_74.Y + e_203.Y + 2)
    else
        e_191.Position = UDim2.new(0, 12, 0.5, -150)
        e_191.Size = UDim2.fromOffset(14, 300)
        e_193.Position = UDim2.new(0, -10, 0.5, 152)
    end
    local e_204 = e_155(e_158(e_196, e_197)) / 100
    e_192.AnchorPoint = e_199 and Vector2.new(0, 0) or Vector2.new(0, 1)
    e_192.Position = e_199 and UDim2.fromScale(0, 0) or UDim2.fromScale(0, 1)
    e_192.Size = UDim2.fromScale(1, math.clamp(e_204, 0.02, 0.98))
    e_193.Text = e_161(e_196, e_197)
end
local function e_205()
    e_187(e_184, nil)
    e_187(e_185, nil)
    e_532.Draw({}, true)
end
e_37(function()
    e_205()
    e_195()
end)


local e_206, e_207, e_208
local function e_209()
    local e_61 = e_96()
    local e_62 = e_61 and e_61.board
    if not e_62 or e_206 == e_62 then return end
    e_206 = e_62
    local e_210 = e_62.showPromotion
    if type(e_210) ~= "function" then return end
    e_208 = rawget(e_62, "showPromotion")
    e_207 = function(e_211, e_176, e_177, e_188, e_212, e_213, e_214, ...)
        if e_33.AutoQueen and not e_35 and type(e_212) == "function" and e_176 ~= e_177
            and (e_214 == nil or (type(e_214) == "table" and table.find(e_214, 5))) then
            task.defer(e_212, 5)
            return
        end
        return e_210(e_211, e_176, e_177, e_188, e_212, e_213, e_214, ...)
    end
    e_62.showPromotion = e_207
end

e_37(function()
    if e_206 and e_207 and rawget(e_206, "showPromotion") == e_207 then
        rawset(e_206, "showPromotion", e_208)
    end
end)




local e_215 = {
    [1] =    { depth = 1,  maxLoss = 1800, timeScale = 0.20 },
    [500] =  { depth = 2,  maxLoss = 1200, timeScale = 0.40 },
    [700] =  { depth = 3,  maxLoss = 800,  timeScale = 0.55 },
    [1240] = { depth = 5,  maxLoss = 420,  timeScale = 0.75 },
    [1350] = { depth = 7,  maxLoss = 300,  timeScale = 0.90 },
    [1600] = { depth = 12, maxLoss = 140,  timeScale = 1.15 },
    [2800] = { depth = 18, maxLoss = 0, timeScale = 2.80 },
}



local e_216 = {
    Gotham =   { label = "Gotham",   desc = "Dynamic attacking, initiative and forcing tactics.", timeScale = 1.05, depthBonus = 1, guardDepth = 13, guardTime = 1.00, switchMargin = 25, risk = 1.15 },
    Hikaru =   { label = "Hikaru",   desc = "Fast tactical calculation and practical complications.", timeScale = 1.00, depthBonus = 1, guardDepth = 14, guardTime = 0.95, switchMargin = 20, risk = 1.05 },
    Rapport =  { label = "Rapport",  desc = "Creative, flexible and less routine candidate selection.", timeScale = 1.05, depthBonus = 0, guardDepth = 12, guardTime = 0.95, switchMargin = 55, risk = 1.35 },
    Sindarov = { label = "Sindarov", desc = "High-energy initiative with tactical verification.", timeScale = 1.12, depthBonus = 2, guardDepth = 14, guardTime = 1.05, switchMargin = 30, risk = 1.20 },
    Gukesh =   { label = "Gukesh",   desc = "Calculation-first precision and deeper verification.", timeScale = 1.25, depthBonus = 2, guardDepth = 16, guardTime = 1.15, switchMargin = 12, risk = 0.90 },
    Magnus =   { label = "Magnus",   desc = "Low-risk positional pressure and endgame-minded choices.", timeScale = 1.25, depthBonus = 1, guardDepth = 16, guardTime = 1.15, switchMargin = 10, risk = 0.85 },
}

local function e_217()
    return e_215[tonumber(e_33.StrengthElo) or 1600] or e_215[1600]
end

local function e_218()
    return e_216[e_33.PlayStyle] or e_216.Magnus
end

local function e_219(e_131, e_220, e_221, e_222)
    local e_223 = e_218()
    local e_108 = math.clamp((tonumber(e_220) or 1) * (e_221.timeScale or 1) * (e_223.timeScale or 1), 0.05, 10)
    if e_131 and e_131.kind == "online" and e_222 and e_131.clocks and e_131.myColor then
        local e_224, e_225 = pcall(function()
            return e_131:clockFor(e_131.myColor, workspace:GetServerTimeNow())
        end)
        local e_226 = e_224 and tonumber(e_225) and e_225 / 1000 or nil
        if e_226 and e_226 > 0 then
            local e_227 = e_131.tc and tonumber(e_131.tc.inc) or 0
            local e_228 = math.max(14, 40 - (#e_131.ucis / 2))
            local e_229 = e_226 / e_228 + e_227 * 0.65
            local e_230 = math.max(0.05, e_226 * 0.18)
            e_108 = math.min(e_108, math.max(0.05, math.min(e_229 * 0.75, e_230)))
        end
    end
    return math.clamp(e_108, 0.05, 10)
end

local function e_231(e_131, e_104)
    if tonumber(e_33.StrengthElo) == 1 then return nil end
    if e_33.EngineBot ~= "Libra" then return nil end
    if not e_33.Book or not e_90.Bot or not e_90.Bot.bookMove then return nil end
    if e_131.kind ~= "online" and e_131.kind ~= "bot" then return nil end
    if e_131.variant ~= nil or (e_131.startFen and e_131.startFen ~= e_68) or #e_104 > 24 then return nil end
    local e_232 = math.clamp(tonumber(e_33.StrengthElo) or 2200, 500, 2800)
    local e_45, e_167 = pcall(e_90.Bot.bookMove, e_104, { rating = e_232 }, { force = not e_59() })
    return e_45 and type(e_167) == "string" and e_167 or nil
end
local function e_233(e_131, e_103, e_104, e_234)
    if tonumber(e_33.StrengthElo) == 1 then
        local e_146 = e_123(e_131)
        if #e_146 == 0 then return nil end
        return e_146[math.random(1, #e_146)]
    end
    if not e_234 or not e_234.best then return nil end
    local e_111 = e_234.best
    if e_234.mate then return e_111 end

    local e_235 = math.clamp(tonumber(e_33.Humanize) or 0, 0, 100)
    if e_235 <= 0 or math.random(1, 100) > e_235 then return e_111 end

    local e_146 = e_123(e_131)
    if #e_146 < 2 then return e_111 end
    local e_221 = e_217()
    local e_223 = e_218()
    local e_236 = (e_221.maxLoss or 0) * (e_223.risk or 1)

    local function e_237(e_167)
        local e_238 = table.clone(e_104)
        table.insert(e_238, e_167)
        local e_99 = e_102(e_103, e_238, 0.05, 4)
        if not e_99 then return nil end
        
        return -e_122(e_99), e_99
    end

    local e_239 = e_237(e_111)
    if not e_239 then return e_111 end
    local e_240 = {}
    for e_164, e_167 in ipairs(e_146) do
        if e_167 ~= e_111 then
            local e_152 = e_237(e_167)
            if e_152 and e_239 - e_152 <= e_236 then
                table.insert(e_240, e_167)
            end
        end
        if e_164 % 4 == 0 then task.wait() end
    end
    if #e_240 == 0 then return e_111 end
    return e_240[math.random(1, #e_240)]
end



local e_241 = {
    Gotham =   { check = 30, capture = 0.030, center = 4,  develop = 2, castle = 1,  hanging = 18, earlyQueen = -5 },
    Hikaru =   { check = 34, capture = 0.032, center = 3,  develop = 2, castle = 0,  hanging = 16, earlyQueen = -3 },
    Rapport =  { check = 12, capture = 0.018, center = 8,  develop = 4, castle = 0,  hanging = 12, earlyQueen = 2 },
    Sindarov = { check = 28, capture = 0.034, center = 4,  develop = 3, castle = 0,  hanging = 17, earlyQueen = -4 },
    Gukesh =   { check = 24, capture = 0.026, center = 5,  develop = 5, castle = 4,  hanging = 22, earlyQueen = -7 },
    Magnus =   { check = 10, capture = 0.022, center = 8,  develop = 6, castle = 12, hanging = 28, earlyQueen = -12 },
}
local e_242 = { p = 100, n = 320, b = 330, r = 500, q = 900, k = 0 }
local e_243 = { {1,2},{2,1},{2,-1},{1,-2},{-1,-2},{-2,-1},{-2,1},{-1,2} }
local e_244 = { {1,0},{1,1},{0,1},{-1,1},{-1,0},{-1,-1},{0,-1},{1,-1} }
local e_245 = { {1,1},{1,-1},{-1,1},{-1,-1} }
local e_246 = { {1,0},{-1,0},{0,1},{0,-1} }

local function e_247(e_248)
    return type(e_248) == "string" and e_248 ~= "" and e_248:upper() == e_248
end

local function e_249(e_103)
    if type(e_103) ~= "string" then return nil end
    local e_250 = e_103:match("^([^%s]+)")
    if not e_250 then return nil end
    local e_183 = {}
    for e_251 = 0, 63 do e_183[e_251] = "" end
    local e_252 = 7
    for e_253 in e_250:gmatch("[^/]+") do
        local e_254 = 0
        for e_255 in e_253:gmatch(".") do
            local e_256 = tonumber(e_255)
            if e_256 then
                e_254 = e_254 + e_256
            elseif e_255:match("^[prnbqkPRNBQK]$") and e_254 < 8 and e_252 >= 0 then
                e_183[e_252 * 8 + e_254] = e_255
                e_254 = e_254 + 1
            else
                return nil
            end
        end
        if e_254 ~= 8 then return nil end
        e_252 = e_252 - 1
    end
    if e_252 ~= -1 then return nil end
    return e_183
end

local function e_257(e_183, e_258, e_259)
    if not e_258 or e_258 < 0 or e_258 > 63 then return false end
    local e_260, e_261 = e_258 % 8, math.floor(e_258 / 8)
    local e_262 = e_261 + (e_259 and -1 or 1)
    if e_262 >= 0 and e_262 < 8 then
        for e_40, e_263 in ipairs({-1, 1}) do
            local e_38 = e_260 + e_263
            if e_38 >= 0 and e_38 < 8 then
                local e_74 = e_183[e_262 * 8 + e_38]
                if e_74 == (e_259 and "P" or "p") then return true end
            end
        end
    end
    for e_40, e_264 in ipairs(e_243) do
        local e_38, e_99 = e_260 + e_264[1], e_261 + e_264[2]
        if e_38 >= 0 and e_38 < 8 and e_99 >= 0 and e_99 < 8 then
            if e_183[e_99 * 8 + e_38] == (e_259 and "N" or "n") then return true end
        end
    end
    for e_40, e_264 in ipairs(e_244) do
        local e_38, e_99 = e_260 + e_264[1], e_261 + e_264[2]
        if e_38 >= 0 and e_38 < 8 and e_99 >= 0 and e_99 < 8 then
            if e_183[e_99 * 8 + e_38] == (e_259 and "K" or "k") then return true end
        end
    end
    local function e_265(e_266, e_267)
        for e_40, e_264 in ipairs(e_266) do
            local e_38, e_99 = e_260 + e_264[1], e_261 + e_264[2]
            while e_38 >= 0 and e_38 < 8 and e_99 >= 0 and e_99 < 8 do
                local e_74 = e_183[e_99 * 8 + e_38]
                if e_74 ~= "" then
                    if e_247(e_74) == e_259 and e_267[e_74:lower()] then return true end
                    break
                end
                e_38, e_99 = e_38 + e_264[1], e_99 + e_264[2]
            end
        end
        return false
    end
    return e_265(e_245, { b = true, q = true })
        or e_265(e_246, { r = true, q = true })
end

local function e_268(e_174, e_269, e_270)
    local e_271 = e_241[e_270] or e_241.Magnus
    local e_183 = e_249(e_269)
    if not e_183 or type(e_174) ~= "string" or #e_174 < 4 then return 0 end
    local function e_171(e_272)
        if type(e_272) ~= "string" or #e_272 ~= 2 then return nil end
        local e_254 = string.byte(e_272, 1) - 97
        local e_252 = string.byte(e_272, 2) - 49
        if e_254 < 0 or e_254 > 7 or e_252 < 0 or e_252 > 7 then return nil end
        return e_252 * 8 + e_254
    end
    local e_176, e_177 = e_171(e_174:sub(1, 2)), e_171(e_174:sub(3, 4))
    if e_176 == nil or e_177 == nil then return 0 end
    local e_248 = e_183[e_176]
    if e_248 == "" then return 0 end
    local e_273 = e_247(e_248)
    local e_274 = e_183[e_177]
    local e_275, e_276 = math.floor(e_176 / 8), e_176 % 8
    local e_277, e_278 = math.floor(e_177 / 8), e_177 % 8
    local e_279 = e_248:lower()
    local e_280 = e_274 ~= ""
    local e_281 = e_269:match("%s%-?([a-h][36])%s")
    if e_279 == "p" and not e_280 and e_276 ~= e_278 and e_281 == e_174:sub(3, 4) then
        e_274 = e_273 and "p" or "P"
        e_280 = true
    end
    local e_282 = table.clone(e_183)
    e_282[e_176] = ""
    if e_279 == "p" and e_280 and e_183[e_177] == "" then
        e_282[e_177 + (e_273 and -8 or 8)] = ""
    end
    local e_283 = e_174:sub(5, 5):lower()
    if e_283:match("^[qrbn]$") then
        e_248 = e_273 and e_283:upper() or e_283
        e_279 = e_283
    end
    e_282[e_177] = e_248
    local e_284 = e_279 == "k" and math.abs(e_278 - e_276) == 2
    if e_284 then
        local e_285 = e_177 > e_176 and (math.floor(e_176 / 8) * 8 + 7) or (math.floor(e_176 / 8) * 8)
        local e_286 = e_177 > e_176 and (e_176 + 1) or (e_176 - 1)
        e_282[e_286] = e_282[e_285]
        e_282[e_285] = ""
    end

    local e_152 = 0
    local e_287 = e_242[(e_274 or ""):lower()] or 0
    local e_288 = e_242[e_279] or 0
    if e_280 then e_152 = e_152 + e_287 * (e_271.capture or 0) - e_288 * 0.006 end
    if e_283:match("^[qrbn]$") then e_152 = e_152 + 25 end

    local e_289 = math.abs(e_278 - 3.5) + math.abs(e_277 - 3.5)
    e_152 = e_152 + math.max(0, 7 - e_289) * (e_271.center or 0)
    if (e_279 == "n" or e_279 == "b") and e_275 == (e_273 and 0 or 7)
        and e_277 ~= e_275 then
        e_152 = e_152 + (e_271.develop or 0)
    end
    if e_284 then e_152 = e_152 + (e_271.castle or 0) end

    local e_290
    local e_291 = e_273 and "k" or "K"
    for e_251 = 0, 63 do
        if e_282[e_251] == e_291 then e_290 = e_251 break end
    end
    if e_290 and e_257(e_282, e_290, e_273) then
        e_152 = e_152 + (e_271.check or 0)
    end

    local e_292 = e_257(e_282, e_177, not e_273)
    local e_293 = e_257(e_282, e_177, e_273)
    if e_292 and not e_293 and e_279 ~= "k" then
        e_152 = e_152 - (e_271.hanging or 0)
    end
    local e_163 = tonumber(e_269:match("%s%d+%s+(%d+)$")) or 1
    if e_279 == "q" and e_163 <= 12 then e_152 = e_152 + (e_271.earlyQueen or 0) end
    return math.clamp(e_152, -60, 60)
end




local function e_294(e_131, e_103, e_104, e_295, e_105, e_108, e_109, e_110, e_269)
    if not e_33.Guardian or tonumber(e_33.StrengthElo) < 1240 or not e_295 or not e_295.best then
        return e_295, "Skipped"
    end
    if tostring(e_295.source or ""):find("Stockfish", 1, true) then
        return e_295, "External Stockfish primary retained; Guardian read-only"
    end
    if e_109 and e_109() then return nil, "Position changed" end

    local e_223 = e_218()
    local e_296 = e_295.best
    if not e_110 or not e_110[e_296] then e_296 = nil end

    local e_297 = math.clamp(math.min(tonumber(e_105) or 8, e_223.guardDepth or 12), 4, 18)
    local e_298 = math.clamp((tonumber(e_108) or 0.5) * (e_223.guardTime or 1) * 0.30, 0.12, 1.25)
    local e_299 = e_107(e_103, e_104, e_298, e_297, e_109, e_110)
    if e_109 and e_109() then return nil, "Position changed" end

    local e_23, e_94 = {}, {}
    local function e_24(e_148)
        if type(e_148) == "string" and e_110 and e_110[e_148] and not e_94[e_148] then
            e_94[e_148] = true
            table.insert(e_23, e_148)
        end
    end
    e_24(e_296)
    e_24(e_299 and e_299.best)

    
    
    local e_300 = {}
    if e_110 then
        for e_148 in pairs(e_110) do
            if type(e_148) == "string" and not e_94[e_148] then
                table.insert(e_300, e_148)
            end
        end
    end
    table.sort(e_300, function(e_61, e_62)
        return e_268(e_61, e_269, e_33.PlayStyle) > e_268(e_62, e_269, e_33.PlayStyle)
    end)
    for e_164 = 1, math.min(5, #e_300) do e_24(e_300[e_164]) end

    local function e_301(e_148)
        local e_238 = table.clone(e_104)
        table.insert(e_238, e_148)
        local e_302 = e_102(e_103, e_238, math.max(0.05, e_298 * 0.12), math.min(10, e_297))
        if not e_302 then return nil, nil, false end
        local e_303 = e_302.mate and tonumber(e_302.mate) > 0
        local e_152 = -e_122(e_302) 
        if e_303 then e_152 = -100000 end
        return e_152, e_302, e_303
    end

    local e_304, e_305, e_239, e_306, e_307 = nil, -math.huge, nil, nil, false
    local e_308 = {}
    for e_164, e_148 in ipairs(e_23) do
        if e_109 and e_109() then return nil, "Position changed" end
        local e_152, e_302, e_309 = e_301(e_148)
        if e_152 ~= nil then
            local e_310 = e_152
            e_308[e_148] = { score = e_152, reply = e_302, mateBlunder = e_309, combined = e_310 }
            if e_310 > e_305 then
                e_304, e_305, e_239, e_306, e_307 = e_148, e_310, e_152, e_302, e_309
            end
        end
        if e_164 % 2 == 0 then task.wait() end
    end
    if e_109 and e_109() then return nil, "Position changed" end

    local e_311 = "Verified"
    local e_312 = e_296 and e_308[e_296] or nil
    if not e_296 and e_304 then
        e_296 = e_304
        e_311 = "Replaced invalid primary move"
    elseif e_304 and e_304 ~= e_296 then
        local e_313 = tonumber(e_223.switchMargin) or 20
        if e_312 and e_312.mateBlunder and not e_307 then
            e_296 = e_304
            e_311 = "Avoided immediate forced mate"
        elseif not e_307 and e_312 and e_305 > e_312.combined + e_313 then
            e_296 = e_304
            e_311 = "Guardian selected a safer style-fit candidate"
        end
    elseif e_312 and e_312.mateBlunder then
        e_311 = "Warning: all checked candidates allow a forced mate"
    end

    if not e_296 then return e_295, "No legal Guardian candidate" end
    local e_314 = table.clone(e_295)
    e_314.best = e_296
    e_314.guardian = e_311
    e_314.guardDepth = e_299 and tonumber(e_299.depth) or e_297
    if e_311 ~= "Verified" then e_314.source = tostring(e_314.source or "Engine") .. " + Guardian" end
    return e_314, e_311
end

local function e_315(e_131, e_174, e_316)
    if not e_59() or not e_33.HumanDelay then return e_33.Delay end
    local e_226
    if e_131.kind == "online" and e_131.clocks and e_131.myColor then
        local e_45, e_317 = pcall(function() return e_131:clockFor(e_131.myColor, workspace:GetServerTimeNow()) end)
        if e_45 and tonumber(e_317) then e_226 = e_317 / 1000 end
    end
    if not e_226 then
        return e_60(e_33.MinThink, math.max(e_33.MinThink, e_33.MaxThink * 0.3))
    end
    if e_33.Panic and e_226 <= e_33.PanicSec then return e_60(0.12, 0.35) end
    local e_318 = e_131.tc and tonumber(e_131.tc.inc) or 0
    local e_163 = #e_131.ucis
    local e_228 = math.max(16, 42 - e_163 / 2)
    local e_55 = (e_226 / e_228 + e_318 * 0.75) * e_60(0.35, 1.55)
    if e_163 < 14 then e_55 = e_55 * 0.45 end
    local e_319 = e_131.ucis[#e_131.ucis]
    local e_320 = e_316 == 1 or (type(e_319) == "string" and type(e_174) == "string" and e_319:sub(3, 4) == e_174:sub(3, 4))
    if e_320 then e_55 = e_55 * 0.35 end
    local e_321 = math.max(e_33.MinThink, math.min(e_33.MaxThink, e_226 * 0.2))
    return math.clamp(tonumber(e_55) or e_33.MinThink, e_33.MinThink, e_321)
end


local e_322 = false
local e_323 = {}
local e_324 = {
    w = 0, l = 0, d = 0, puzzles = 0,
    eval = nil, whiteCp = nil, mateWhite = nil, best = nil, depth = 0,
    source = nil, guardian = "Idle", searching = false, status = "Waiting for a position",
}
local function e_325(e_131)
    local e_326 = e_131.pz
    if type(e_326) ~= "table" or e_326.live or type(e_326.sol) ~= "table" then return nil end
    local e_167 = e_326.sol[e_326.step]
    return type(e_167) == "string" and e_167 or nil
end
local e_327 = { key = nil, res = nil, session = nil, fails = {}, threat = nil, multiLines = nil }
do
    local e_534 = { cache = {}, lastRequest = 0, cooldownUntil = 0, inFlight = false }
    e_327.FetchMultiPV = function(e_535, e_536, e_537)
        if not e_33.MultiArrow or type(e_535) ~= "string" or type(e_536) ~= "table" then return nil end
        local e_538 = e_534.cache[e_535]
        if e_538 then return e_538 end
        local e_539 = os.clock()
        if e_534.inFlight or e_539 < e_534.cooldownUntil or e_539 - e_534.lastRequest < 1.25 then return nil end
        if e_537 and e_537() then return nil end
        e_534.inFlight = true
        e_534.lastRequest = e_539
        local e_540, e_541 = pcall(function()
            local e_542 = "https://lichess.org/api/cloud-eval?fen=" .. e_10:UrlEncode(e_535) .. "&multiPv=5"
            local e_543 = e_30 or e_22()
            local e_544
            if e_543 then
                local e_545, e_546 = pcall(e_543, {
                    Url = e_542, Method = "GET", Headers = { ["Accept"] = "application/json" }, Timeout = 7,
                })
                if not e_545 then error(tostring(e_546)) end
                e_544 = e_546
            else
                local e_545, e_546 = pcall(function() return game:HttpGet(e_542) end)
                if not e_545 then error(tostring(e_546)) end
                e_544 = { Body = e_546, StatusCode = 200 }
            end
            if type(e_544) == "string" then e_544 = { Body = e_544, StatusCode = 200 } end
            if type(e_544) ~= "table" then error("unsupported cloud-eval response") end
            local e_545 = tonumber(e_544.StatusCode or e_544.Status or e_544.status)
            if e_545 == 429 then
                e_534.cooldownUntil = os.clock() + 60
                error("cloud-eval rate limit; paused for 60 seconds")
            end
            if e_545 == 404 then return nil end
            if e_545 and (e_545 < 200 or e_545 >= 300) then error("cloud-eval HTTP " .. tostring(e_545)) end
            local e_546 = e_544.Body or e_544.body or e_544.ResponseBody
            if type(e_546) ~= "string" or e_546 == "" then error("empty cloud-eval body") end
            local e_547 = e_10:JSONDecode(e_546)
            if type(e_547) ~= "table" or type(e_547.pvs) ~= "table" then return nil end
            local e_548 = e_535:match("%s([wb])%s") or "w"
            local e_549 = e_548 == "w" and 1 or -1
            local e_550, e_551 = {}, {}
            for e_552, e_553 in ipairs(e_547.pvs) do
                if e_552 > 5 then break end
                if type(e_553) == "table" and type(e_553.moves) == "string" then
                    local e_554 = string.lower(e_553.moves:match("^(%S+)" ) or "")
                    local e_555 = tonumber(e_553.cp)
                    local e_556 = tonumber(e_553.mate)
                    local e_557 = e_555 and (e_555 * e_549) or nil
                    if not e_557 and e_556 then e_557 = (e_556 > 0 and 100000 or -100000) * e_549 end
                    if e_554:match("^[a-h][1-8][a-h][1-8][qrbn]?$") and e_536[e_554] and e_557 and not e_551[e_554] then
                        e_551[e_554] = true
                        table.insert(e_550, { move = e_554, score = e_557, cp = e_557, depth = tonumber(e_547.depth), pv = e_553.moves, rank = e_552 })
                    end
                end
            end
            if #e_550 > 1 then
                table.sort(e_550, function(e_558, e_559) return e_558.score > e_559.score end)
                e_534.cache[e_535] = e_550
                return e_550
            end
            return nil
        end)
        e_534.inFlight = false
        if e_540 then return e_541 end
        return nil
    end
end
local function e_328(e_131, e_174, e_234, e_103, e_104)
    if e_322 then return end
    e_322 = true
    local e_329, e_330 = false, false
    local e_20 = e_327.key
    local e_535, e_536 = pcall(function()
        local e_61 = e_96()
        local e_331 = #e_131.ucis
        local e_175 = e_169(e_131)
        local function e_109()
            if e_35 or not e_61 or e_61.session ~= e_131 or e_131.over or #e_131.ucis ~= e_331 or not e_168(e_131) then return true end
            if e_175 and e_169(e_131) ~= e_175 then return true end
            return false
        end
        local e_332 = e_131.kind == "puzzle" or e_131.kind == "rush"
        local e_333
        if e_332 then
            local e_326 = e_131.pz
            local e_55 = os.clock()
            while e_326 and e_326.busy and os.clock() - e_55 < 4 do task.wait(0.05) end
            if not e_326 or e_326.done or e_326.wrong then return end
            e_174 = e_325(e_131) or e_174 or (e_234 and e_234.best)
            
            local e_334 = e_326.run
            local e_255 = e_334 and e_334.token
            if e_59() and e_131.kind == "rush" and e_255 and not e_323[e_255] and e_326.step == 1 and math.random() < 0.03 then
                local e_146 = e_123(e_131)
                local e_335 = {}
                for e_40, e_167 in ipairs(e_146) do if e_167 ~= e_174 then table.insert(e_335, e_167) end end
                if #e_335 > 0 then
                    e_323[e_255] = true
                    e_174 = e_335[math.random(1, #e_335)]
                end
            end
            e_333 = e_33.PuzzleDelay > 0 and e_33.PuzzleDelay * e_60(0.6, 1.4) or e_33.Delay
        else
            e_174 = e_174 or e_233(e_131, e_103, e_104, e_234)
            e_333 = e_315(e_131, e_174, #e_123(e_131))
        end
        if not e_174 then return end
        local e_336 = 0
        if e_131.kind == "online" and tonumber(e_131.turnStart) then
            e_336 = math.max(0, workspace:GetServerTimeNow() - e_131.turnStart)
        end
        local e_337 = math.max(0, e_333 - e_336)
        local e_55 = os.clock()
        while os.clock() - e_55 < e_337 do
            if e_109() then return end
            task.wait(0.05)
        end
        if e_109() then return end
        if e_175 and e_169(e_131) ~= e_175 then return end
        e_329 = e_173(e_131, e_174, e_175)
        e_330 = not e_329
    end)
    if not e_535 then
        e_330 = true
        warnLog("Autoplay task failed:", tostring(e_536))
    end
    e_322 = false
    
    if e_330 and e_20 and e_327.key == e_20 and not e_35 then
        e_327.fails[e_20] = (e_327.fails[e_20] or 0) + 1
        if e_327.fails[e_20] <= 4 then
            task.wait(0.3)
            if e_327.key == e_20 then e_327.key = nil end
        end
    else
        if e_20 then e_327.fails[e_20] = nil end
    end
end


local function e_338()
    local e_61 = e_96()
    if not e_61 then return end
    e_209()
    local e_131 = e_61.session
    if not e_165(e_131) or e_131.over then
        e_324.searching = false
        e_324.status = e_131 and e_131.over and "Game ended" or "Waiting for a position"
        e_324.eval, e_324.whiteCp, e_324.mateWhite = nil, nil, nil
        e_324.best, e_324.depth, e_324.source = nil, 0, nil
        e_205()
        e_327.key = nil
        return
    end
    local e_339 = e_131.kind == "online" or e_131.kind == "bot"
    local e_332 = e_131.kind == "puzzle" or e_131.kind == "rush"
    local e_340 = (e_339 and (e_33.AutoMove or (e_131.kind == "bot" and e_33.BotFarm)))
        or (e_332 and (e_33.AutoSolve or (e_131.kind == "rush" and e_33.AutoSprint)))
    local e_341 = (e_339 or e_33.Everywhere)
        and (e_33.EvalIndicator or e_33.BestArrow or e_33.MultiArrow or e_33.ThreatArrow or e_33.EvalBar or e_33.StatsHUD)
    if not e_340 and not e_341 then
        e_205()
        e_327.key = nil
        return
    end
    local e_342 = #e_131.ucis
    local e_163 = e_340 and e_342 or math.min(tonumber(e_131.viewPly) or e_342, e_342)
    local e_20 = tostring(e_131) .. "#" .. e_342 .. "#" .. e_163
        .. "#" .. tostring(e_33.EngineBot) .. "#" .. tostring(e_33.StrengthElo)
        .. "#" .. tostring(e_33.Humanize) .. "#" .. tostring(e_33.Depth) .. "#" .. tostring(e_33.Think)
        .. "#" .. tostring(e_33.EvalIndicator) .. "#" .. tostring(e_33.BestArrow) .. "#" .. tostring(e_33.MultiArrow)
        .. "#" .. tostring(e_33.ThreatArrow) .. "#" .. tostring(e_33.EvalBar) .. "#" .. tostring(e_33.PlayStyle) .. "#" .. tostring(e_33.Guardian)
        .. "#" .. tostring(e_33.MultiArrowCount)
        .. "#" .. tostring(e_340) .. "#" .. tostring(e_33.AutoMove)
    if e_20 == e_327.key then
        if e_341 and e_327.session == e_131 and e_327.res then
            if e_33.BestArrow and not e_33.MultiArrow and e_327.res.best then
                e_189(e_184, e_327.res.best, Color3.fromRGB(90, 200, 120))
            else
                e_187(e_184, nil)
            end
            if e_33.ThreatArrow and e_163 == e_342 and e_327.threat then
                e_189(e_185, e_327.threat, Color3.fromRGB(230, 80, 80))
            else
                e_187(e_185, nil)
            end
            if e_33.MultiArrow and e_327.multiLines then e_532.Draw(e_327.multiLines, nil, e_327.res.best, e_327.res.mate and nil or e_327.res.score) end
            if e_33.EvalBar then e_198(e_327.res, e_327.fen) end
        end
        if e_33.EngineBot == "Stockfish" and tonumber(e_33.StrengthElo) ~= 1 and e_163 == e_342
            and e_327.session == e_131
            and (not e_327.res or not tostring(e_327.res.source or ""):find("Stockfish 19 NNUE API", 1, true))
            and os.clock() >= math.max(e_126, e_531) then
            e_327.key = nil
        else
            return
        end
    end
    e_327.key = e_20
    e_327.res, e_327.session, e_327.threat, e_327.fen = nil, nil, nil, nil
    e_327.multiLines = nil
    e_532.Draw({}, true)
    if e_33.EngineBot == "Stockfish" and tonumber(e_33.StrengthElo) ~= 1 and e_163 == e_342 and e_531 <= os.clock() then
        e_531 = os.clock() + 2
    end
    local e_343 = e_163 == e_342 and e_168(e_131)
    local e_103, e_104 = e_162(e_131, e_163)
    local e_344 = e_131.viewPly

    
    if e_340 and e_343 then
        local e_320 = e_332 and e_325(e_131) or (not e_332 and e_231(e_131, e_104))
        if e_320 then
            e_324.searching = false
            e_324.status = "Opening book move selected"
            e_324.eval, e_324.whiteCp, e_324.mateWhite = "Book move (not evaluated)", nil, nil
            e_324.best, e_324.depth, e_324.source = e_320, 0, "Libra Opening Book"
            e_327.res, e_327.session, e_327.fen, e_327.threat = { best = e_320, source = "Libra Opening Book" }, e_131, e_103, nil
            if e_33.BestArrow and e_341 then e_189(e_184, e_320, Color3.fromRGB(90, 200, 120)) end
            task.spawn(e_328, e_131, e_320, nil, e_103, e_104)
            return
        end

        
        
        if e_339 and tonumber(e_33.StrengthElo) == 1 then
            local e_146 = e_123(e_131)
            if #e_146 == 0 then
                e_324.searching = false
                e_324.status = "No legal moves available"
                e_324.eval, e_324.whiteCp, e_324.mateWhite = "Unavailable", nil, nil
                e_324.best, e_324.depth, e_324.source = "-", 0, "Libra Random (ELO 1)"
                return
            end
            local e_345 = e_146[math.random(1, #e_146)]
            e_324.searching = false
            e_324.status = "ELO 1: random legal move selection (no evaluation)"
            e_324.guardian = "Bypassed for ELO 1"
            e_324.eval, e_324.whiteCp, e_324.mateWhite = "Not evaluated", nil, nil
            e_324.best, e_324.depth, e_324.source = e_345, 0, "Libra Random (ELO 1)"
            e_327.res, e_327.session, e_327.fen, e_327.threat = { best = e_345, source = "Libra Random (ELO 1)" }, e_131, e_103, nil
            if e_341 and e_33.BestArrow then
                e_189(e_184, e_345, Color3.fromRGB(90, 200, 120))
            else
                e_187(e_184, nil)
            end
            task.spawn(e_328, e_131, e_345, nil, e_103, e_104)
            return
        end
    end

    local e_221 = e_217()
    local e_346 = e_332 and e_33.PuzzleThink or e_33.Think
    local e_108 = e_219(e_131, e_346, e_221, e_343)
    if not e_343 then e_108 = math.min(e_108, 0.6) end

    local e_223 = e_218()
    local e_347 = (e_332 and (e_33.Depth + 2) or e_33.Depth) + (e_223.depthBonus or 0)
    local e_105 = math.max(1, math.min(18, e_347, e_221.depth))
    local e_348 = nil
    if e_163 == e_342 then
        e_348 = e_123(e_131)
        local e_349 = false
        pcall(function() e_349 = e_131.engine:inCheck() end)
        if e_349 then e_105 = math.min(30, e_105 + 2) end
        if #e_348 > 0 and #e_348 <= 3 then e_105 = math.min(30, e_105 + 1) end
    end
    if e_348 and #e_348 <= 3 then e_108 = math.min(10, e_108 * 1.20) end

    e_324.searching = true
    e_324.status = "Analyzing position"
    e_324.eval = nil
    e_324.whiteCp = nil
    e_324.mateWhite = nil
    e_324.best = nil
    e_324.depth = 0
    e_324.source = e_33.EngineBot == "Stockfish" and "Stockfish API → Libra Local fallback" or "Libra Local"
    e_324.guardian = e_33.Guardian and "Pending" or "Disabled"

    local e_110 = nil
    if e_348 then
        e_110 = {}
        for e_40, e_148 in ipairs(e_348) do e_110[e_148] = true end
    end

    local function e_109()
        return e_35 or e_327.key ~= e_20 or e_61.session ~= e_131 or #e_131.ucis ~= e_342
            or e_131.over or (not e_340 and e_131.viewPly ~= e_344)
    end

    local e_234
    if e_33.EngineBot == "Stockfish" and e_163 == e_342 and e_131.engine and type(e_131.engine.getFen) == "function" then
        local e_350, e_351 = pcall(function() return e_131.engine:getFen() end)
        if e_350 and type(e_351) == "string" then
            e_234 = e_130(e_131, e_351, e_105, e_109)
        else
            e_127("Could not read the live board FEN for Stockfish", 2)
        end
    end
    
    if not e_234 and e_163 == e_342 and e_33.EngineBot == "Stockfish" and (tonumber(e_33.StrengthElo) or 0) >= 2800 then
        e_324.searching = false
        e_324.status = "Stockfish unavailable; waiting for recovery (local fallback blocked)"
        e_324.eval = "Unavailable"
        e_324.whiteCp, e_324.mateWhite = nil, nil
        e_324.best, e_324.depth = "-", 0
        e_324.source = "No move issued; waiting for Stockfish"
        e_324.guardian = "Not run; no verified engine result"
        e_532.Draw({}, true)
        e_187(e_184, nil)
        e_187(e_185, nil)
        return
    end
    if not e_234 then
        e_234 = e_107(e_103, e_104, e_108, e_105, e_109, e_110)
    end
    if e_109() then e_327.key = nil return end

    if e_234 and e_343 and e_110 and e_33.Guardian and tonumber(e_33.StrengthElo) >= 1240 then
        local e_352, e_353 = e_294(e_131, e_103, e_104, e_234, e_105, e_108, e_109, e_110, e_169(e_131))
        if e_109() then e_327.key = nil return end
        if e_352 then
            e_234 = e_352
            e_324.guardian = e_353 or e_352.guardian or "Verified"
        else
            e_324.guardian = e_353 or "No result"
        end
    else
        e_324.guardian = e_33.Guardian and "Read-only / not our turn" or "Disabled"
    end

    if e_234 and e_110 and not e_110[e_234.best] then
        warnLog("Final move failed legal-list validation; retrying local recovery search")
        local e_121 = e_107(e_103, e_104, math.min(1.0, e_108), math.max(1, math.min(e_105, 16)), e_109, e_110)
        if e_121 and e_121.best and e_110[e_121.best] then
            e_234 = e_121
            e_324.guardian = "Replaced illegal result with legal recovery"
        else
            e_234 = nil
            e_324.guardian = "No legal engine move"
        end
    end
    if e_109() then e_327.key = nil return end
    e_327.res, e_327.session, e_327.fen = e_234, e_131, e_103
    e_327.multiLines = e_234 and type(e_234.lines) == "table" and table.clone(e_234.lines) or {}
    if e_234 and type(e_234.best) == "string" then
        local e_560 = false
        for e_561, e_562 in ipairs(e_327.multiLines) do
            if type(e_562) == "table" and e_562.move == e_234.best then e_560 = true break end
        end
        if not e_560 and tonumber(e_234.score) then
            table.insert(e_327.multiLines, { move = e_234.best, score = tonumber(e_234.score), cp = tonumber(e_234.score) })
        end
    end
    if e_33.MultiArrow and #e_327.multiLines > 0 then
        e_532.Draw(e_327.multiLines, true, e_234 and e_234.best, e_234 and (e_234.mate and nil or e_234.score))
    end
    if e_33.MultiArrow and #e_327.multiLines < 2 and e_110 then
        local e_563, e_564, e_565 = e_131, e_20, e_103
        task.spawn(function()
            local e_566 = e_327.FetchMultiPV(e_565, e_110, e_109)
            if e_566 and not e_109() and e_327.key == e_564 and e_327.session == e_563 then
                local e_567 = {}
                local e_568 = {}
                for e_569, e_570 in ipairs(e_327.multiLines or {}) do
                    if type(e_570) == "table" and type(e_570.move) == "string" and not e_568[e_570.move] then
                        e_568[e_570.move] = true
                        table.insert(e_567, e_570)
                    end
                end
                for e_569, e_570 in ipairs(e_566) do
                    if type(e_570) == "table" and type(e_570.move) == "string" and not e_568[e_570.move] then
                        e_568[e_570.move] = true
                        table.insert(e_567, e_570)
                    end
                end
                e_327.multiLines = e_567
                e_532.Draw(e_567, true, e_327.res and e_327.res.best, e_327.res and (e_327.res.mate and nil or e_327.res.score))
            end
        end)
    end
    e_324.searching = false
    e_324.status = e_234 and "Evaluation ready" or "No valid engine result"
    e_324.eval = e_234 and e_161(e_234, e_103) or "Unavailable"
    e_324.whiteCp = e_234 and e_158(e_234, e_103) or nil
    e_324.mateWhite = e_234 and e_159(e_234, e_103) or nil
    e_324.best = e_234 and e_234.best or "-"
    e_324.depth = e_234 and tonumber(e_234.depth) or 0
    e_324.source = e_234 and (e_234.source or (e_33.EngineBot == "Stockfish" and "Stockfish API" or "Libra Local")) or "No result"
    if e_234 and e_33.EngineBot == "Stockfish" and not tostring(e_234.source or ""):find("Stockfish", 1, true) then
        e_324.source = "Libra Local fallback: " .. tostring(e_125 or "Stockfish unavailable")
    end
    if e_341 and e_33.BestArrow and not e_33.MultiArrow and e_234 and e_234.best then e_189(e_184, e_234.best, Color3.fromRGB(90, 200, 120)) else e_187(e_184, nil) end
    if e_341 and e_33.EvalBar then e_198(e_234, e_103) end
    if e_341 and e_33.ThreatArrow and e_163 == e_342 and not e_332 then
        local e_354, e_355 = pcall(function()
            local e_356 = e_131.engine
            if e_356:inCheck() then return nil end
            local e_357 = string.split(e_356:getFen(), " ")
            e_357[2] = e_357[2] == "w" and "b" or "w"
            e_357[4] = "-"
            local e_99 = e_102(table.concat(e_357, " "), {}, 0.12, 5)
            return e_99 and e_99.best
        end)
        e_327.threat = e_354 and e_355 or nil
        e_189(e_185, e_327.threat, Color3.fromRGB(230, 80, 80))
    else
        e_327.threat = nil
        e_187(e_185, nil)
    end
    if e_340 and e_343 and e_234 then task.spawn(e_328, e_131, nil, e_234, e_103, e_104) end
end
task.spawn(function()
    while not e_35 do
        task.wait(0.05)
        pcall(e_338)
    end
end)
task.spawn(function()
    while not e_35 do
        task.wait(0.3)
        if e_33.EvalBar and e_196 then pcall(e_198, nil) elseif not e_33.EvalBar then e_195() end
    end
end)


local function e_358(e_359)
    local e_74 = e_359
    while e_74 and e_74:IsA("GuiObject") do
        if not e_74.Visible then return false end
        if e_74:IsA("CanvasGroup") and e_74.GroupTransparency > 0.95 then return false end
        e_74 = e_74.Parent
    end
    if e_74 and e_74:IsA("LayerCollector") and not e_74.Enabled then return false end
    return true
end
local function e_360(e_361)
    if firesignal then
        if pcall(firesignal, e_361.Activated) then return true end
    end
    if getconnections then
        local e_362, e_85 = pcall(getconnections, e_361.Activated)
        if e_362 and type(e_85) == "table" and #e_85 > 0 then
            for e_40, e_56 in ipairs(e_85) do
                pcall(function() if e_56.Fire then e_56:Fire() elseif e_56.Function then e_56.Function() end end)
            end
            return true
        end
    end
    if e_16 then
        local e_201 = Vector2.zero
        local e_202 = e_361:FindFirstAncestorOfClass("ScreenGui")
        if e_202 and not e_202.IgnoreGuiInset then e_201 = e_12:GetGuiInset() end
        local e_74 = e_361.AbsolutePosition + e_361.AbsoluteSize / 2 + e_201
        pcall(function()
            e_16:SendMouseButtonEvent(e_74.X, e_74.Y, 0, true, game, 0)
            task.wait(0.05)
            e_16:SendMouseButtonEvent(e_74.X, e_74.Y, 0, false, game, 0)
        end)
        return true
    end
    return false
end
local function e_363(e_364)
    local e_61 = e_96()
    local e_365 = (e_61 and e_61.gui) or e_17:FindFirstChild("PlayerGui")
    if not e_365 then return false end
    for e_40, e_264 in ipairs(e_365:GetDescendants()) do
        if (e_264:IsA("TextLabel") or e_264:IsA("TextButton")) and table.find(e_364, e_264.Text) and e_358(e_264) then
            local e_361 = e_264:IsA("GuiButton") and e_264 or e_264:FindFirstAncestorWhichIsA("GuiButton")
            if e_361 and e_361.AbsoluteSize.X > 0 and e_358(e_361) then return e_360(e_361) end
        end
    end
    return false
end


local function e_366(e_74)
    if e_35 or type(e_74) ~= "table" then return end
    local e_61 = e_96()
    local e_131 = e_61 and e_61.session
    if e_74.type == "challenge" and e_33.AutoChallenge and e_74.id then
        task.wait(e_59() and e_60(1, 2.5) or e_33.Delay)
        e_97({ type = "challengeResponse", accept = true, id = e_74.id })
        if e_61 and e_61.modals and e_61.modals.challengeGone then pcall(e_61.modals.challengeGone, e_74.id) end
    elseif e_74.type == "drawOffer" and e_33.SmartDraw and e_131 and e_131.id == e_74.id and e_327.session == e_131 and e_327.res then
        local e_156 = e_122(e_327.res) * (e_131.myColor or 1)
        local e_367 = e_156 <= -e_33.DrawAt * 100
        if e_367 or e_156 >= 100 then
            task.wait(e_59() and e_60(1, 3) or e_33.Delay)
            if e_61.respondDraw then pcall(e_61.respondDraw, e_367) else e_97({ type = "drawResponse", id = e_131.id, accept = e_367 }) end
        end
    elseif e_74.type == "rematchOffer" and e_33.AutoRematch and e_131 and e_131.id == e_74.id then
        task.wait(e_59() and e_60(1, 2.5) or e_33.Delay)
        if e_61.rematch then pcall(e_61.rematch) else e_97({ type = "rematch", id = e_74.id }) end
    elseif e_74.type == "gameEnd" and e_131 and e_131.id == e_74.id and e_131.myColor then
        local e_99 = e_74.result
        if e_99 == "1/2-1/2" then e_324.d = e_324.d + 1
        elseif e_99 == "1-0" or e_99 == "0-1" then
            if (e_99 == "1-0") == (e_131.myColor == 1) then e_324.w = e_324.w + 1 else e_324.l = e_324.l + 1 end
        end
    end
end
if e_71.Event then e_71.Event.OnClientEvent:Connect(function(e_74) task.spawn(pcall, e_366, e_74) end) end


local e_368
local e_369 = { overKey = nil, overAt = 0, rematched = false, queueAt = 0, botAt = 0, nextAt = 0, sprintAt = 0,
    puzzleId = nil, puzzleSeen = 0, counted = {}, botOver = nil }
local function e_370(e_61)
    local e_45, e_48 = pcall(e_61.inLiveGame)
    return e_45 and e_48
end
local function e_371(e_61)
    if os.clock() - e_369.queueAt < 5 then return end
    e_369.queueAt = os.clock()
    if e_61 and e_61.startSearch then pcall(e_61.startSearch, e_33.TC) else e_97({ type = "queue", tc = e_33.TC }) end
end
local function e_372()
    local e_61 = e_96()
    if not e_61 then
        if e_33.AutoQueue then e_371(nil) end
        return
    end
    local e_131 = e_61.session
    
    if e_131 and (e_131.kind == "online" or e_131.kind == "bot") and e_131.over and e_165(e_131) and #e_131.ucis > 1 then
        if not e_368 or e_368.ref ~= e_131 then
            e_368 = { ref = e_131, startFen = e_131.startFen, ucis = table.clone(e_131.ucis), sans = table.clone(e_131.sans or {}), myColor = e_131.myColor }
            if e_131.kind == "bot" and e_131.result and e_131.myColor then
                if e_131.result == "1/2-1/2" then e_324.d = e_324.d + 1
                elseif (e_131.result == "1-0") == (e_131.myColor == 1) then e_324.w = e_324.w + 1 else e_324.l = e_324.l + 1 end
            end
        end
    end
    
    if e_131 and e_131.kind == "puzzle" and type(e_131.pz) == "table" and e_131.pz.done and type(e_131.pz.data) == "table" and e_131.pz.data.id then
        local e_73 = e_131.pz.data.id
        if not e_369.counted[e_73] and not e_131.pz.missed then e_369.counted[e_73] = true e_324.puzzles = e_324.puzzles + 1 end
    end

    
    if e_131 and e_131.kind == "online" and e_131.over then
        local e_47 = tostring(e_131)
        if e_47 ~= e_369.overKey then e_369.overKey, e_369.overAt, e_369.rematched = e_47, os.clock(), false end
        if e_33.AutoRematch and not e_369.rematched then
            e_369.rematched = true
            task.wait(e_59() and e_60(1.5, 3) or e_33.Delay)
            pcall(e_61.rematch)
        end
        local e_373 = e_33.AutoRematch and 8 or (e_59() and 4 or 0.5)
        if e_33.AutoQueue and os.clock() - e_369.overAt > e_373 then e_371(e_61) end
        return
    end
    if e_33.AutoQueue and not e_370(e_61) and not e_61.searching and not e_61.joining then e_371(e_61) end

    
    if e_33.BotFarm and not e_61.searching and not e_61.joining then
        if e_131 and e_131.kind == "bot" and e_131.over then
            if e_369.botOver ~= e_131 then e_369.botOver, e_369.botAt = e_131, os.clock() end
            if os.clock() - e_369.botAt >= e_33.FarmWait then
                local e_188 = e_33.BotColor == "White" and "white" or (e_33.BotColor == "Black" and "black" or "random")
                e_369.botAt = os.clock() + 3
                pcall(e_61.startBotGame, e_33.BotId, e_188)
            end
        elseif not e_370(e_61) and os.clock() - e_369.botAt > 3 then
            e_369.botAt = os.clock()
            local e_188 = e_33.BotColor == "White" and "white" or (e_33.BotColor == "Black" and "black" or "random")
            pcall(e_61.startBotGame, e_33.BotId, e_188)
        end
    end

    
    if e_33.AutoNext and not e_370(e_61) and os.clock() >= e_369.nextAt then
        if not e_131 or e_131.kind ~= "puzzle" then
            e_369.nextAt = os.clock() + 4
            pcall(e_61.openPuzzles)
        else
            local e_326 = e_131.pz
            local e_73 = type(e_326) == "table" and type(e_326.data) == "table" and e_326.data.id
            if e_73 ~= e_369.puzzleId then e_369.puzzleId, e_369.puzzleSeen = e_73, os.clock() end
            local e_374 = e_131.over or (type(e_326) == "table" and e_326.done)
            local e_375 = os.clock() - e_369.puzzleSeen > 40
            if e_374 or e_375 then
                e_369.nextAt = os.clock() + (e_59() and e_60(1.2, 2.5) or 0.6)
                task.wait(e_59() and e_60(0.6, 1.4) or e_33.Delay)
                if not e_363({ "Next", "Next Puzzle" }) then
                    pcall(e_61.goHome)
                    task.wait(0.3)
                    pcall(e_61.openPuzzles)
                end
                e_369.puzzleSeen = os.clock()
            end
        end
    end

    
    if e_33.AutoSprint and not e_370(e_61) and os.clock() - e_369.sprintAt > 5 then
        local e_376 = e_131 and e_131.kind == "rush" and not e_131.over
        if not e_376 then
            e_369.sprintAt = os.clock()
            pcall(e_61.openRush)
            task.wait(e_59() and e_60(0.8, 1.6) or 0.6)
            e_363({ "Start", "Play Again" })
        end
    end
end
task.spawn(function()
    while not e_35 do
        task.wait(0.5)
        pcall(e_372)
    end
end)


local function e_377()
    local e_61 = e_96()
    if not e_61 then return 0 end
    local e_55 = type(e_61.tasks) == "table" and tonumber(e_61.tasks.tokens)
    if not e_55 and type(e_61.profile) == "table" then e_55 = tonumber(e_61.profile.tokens) end
    return e_55 or 0
end
task.spawn(function()
    local e_378 = 0
    while not e_35 do
        task.wait(e_59() and 6 or 2)
        if e_33.AutoCrate and os.clock() >= e_378 then
            pcall(function()
                if e_377() < e_67 then
                    local e_99 = e_98({ type = "tasks" })
                    if type(e_99) == "table" and e_96() then e_96().tasks = e_99 end
                    if e_377() < e_67 then e_378 = os.clock() + 30 return end
                end
                local e_99 = e_98({ type = "openCrate", crate = e_33.Crate })
                if type(e_99) == "table" and e_99.ok then
                    e_54("Crate", "Opened a crate.", "Success")
                else
                    e_378 = os.clock() + 30
                end
            end)
        end
    end
end)
local function e_379(e_380)
    e_380 = math.max(0, math.floor(tonumber(e_380) or 0))
    local function e_381(e_382) local e_80 = e_382 - 1 return 25 * (e_80 * (e_80 + 1) / 2 + e_80) end
    local e_382 = 1
    while e_381(e_382 + 1) <= e_380 and e_382 < 10000 do e_382 = e_382 + 1 end
    return e_382
end


local function e_383(e_384)
    local e_359 = e_368
    local e_61 = e_96()
    local e_131 = e_61 and e_61.session
    if (not e_359) and e_131 and e_165(e_131) and #e_131.ucis > 1 then
        e_359 = { startFen = e_131.startFen, ucis = table.clone(e_131.ucis), sans = table.clone(e_131.sans or {}), myColor = e_131.myColor }
    end
    if not e_359 or #e_359.ucis < 2 then e_54("Review", "Finish a game first.", "Warning") return end
    if not e_90.Bot then e_54("Review", "The engine isn't available here.", "Error") return end
    local e_382 = #e_359.ucis
    local e_385 = {}
    for e_164 = 0, e_382 do
        local e_386 = {}
        for e_387 = 1, e_164 do e_386[e_387] = e_359.ucis[e_387] end
        local e_99 = e_102(e_359.startFen, e_386, e_33.ReviewTime, 14)
        e_385[e_164] = e_99 and e_122(e_99) or (e_385[e_164 - 1] or 0)
        if e_164 % 4 == 0 then pcall(function() e_384:SetDesc(string.format("Reviewing... %d/%d", e_164, e_382)) end) end
        task.wait()
        if e_35 then return end
    end
    local e_388 = 1
    if type(e_359.startFen) == "string" and string.split(e_359.startFen, " ")[2] == "b" then e_388 = -1 end
    local e_389 = { [1] = { acc = 0, n = 0, b = 0, m = 0, i = 0, worst = nil, wl = 0 },
        [-1] = { acc = 0, n = 0, b = 0, m = 0, i = 0, worst = nil, wl = 0 } }
    for e_164 = 1, e_382 do
        local e_390 = (e_164 % 2 == 1) and e_388 or -e_388
        local e_391, e_237 = e_385[e_164 - 1] * e_390, e_385[e_164] * e_390
        local e_392 = math.max(0, e_391 - e_237)
        local e_393, e_394 = e_155(e_391), e_155(e_237)
        local e_395 = e_394 >= e_393 and 100 or math.clamp(103.1668 * math.exp(-0.04354 * (e_393 - e_394)) - 3.1669, 0, 100)
        local e_55 = e_389[e_390]
        e_55.acc, e_55.n = e_55.acc + e_395, e_55.n + 1
        if e_392 >= 300 then e_55.b = e_55.b + 1 elseif e_392 >= 120 then e_55.m = e_55.m + 1 elseif e_392 >= 60 then e_55.i = e_55.i + 1 end
        if e_392 > e_55.wl then
            local e_396 = math.floor((e_164 + (e_388 == 1 and 1 or 2)) / 2)
            local e_397 = e_392 >= 300 and "??" or (e_392 >= 120 and "?" or "?!")
            e_55.wl = e_392
            e_55.worst = string.format("%d%s %s%s (-%.1f)", e_396, e_390 == 1 and "." or "...", tostring(e_359.sans[e_164] or e_359.ucis[e_164]), e_397, e_392 / 100)
        end
    end
    local function e_398(e_56, e_399)
        local e_55 = e_389[e_56]
        local e_395 = e_55.n > 0 and e_55.acc / e_55.n or 0
        return string.format("%s local-engine estimated accuracy: %.1f%%  |  %d blunders, %d mistakes, %d inaccuracies%s", e_399, e_395, e_55.b, e_55.m, e_55.i,
            e_55.worst and ("\n   worst: " .. e_55.worst) or "")
    end
    local e_400 = e_359.myColor
    local e_401 = e_400 == 1 and "You (White)" or (e_400 == -1 and "Opponent (White)" or "White")
    local e_402 = e_400 == -1 and "You (Black)" or (e_400 == 1 and "Opponent (Black)" or "Black")
    pcall(function() e_384:SetDesc(e_398(1, e_401) .. "\n" .. e_398(-1, e_402)) end)
end


local function e_403(e_404)
    if e_69[e_404.UserId] then return true end
    local e_405 = e_31 and e_31:GetAttribute("ModIds")
    if type(e_405) == "string" then
        for e_396 in e_405:gmatch("%d+") do if tonumber(e_396) == e_404.UserId then return true end end
    end
    return false
end
local e_406 = { "AutoMove", "BotFarm", "AutoSolve", "AutoSprint", "BestArrow", "MultiArrow", "ThreatArrow", "EvalBar" }
local function e_407(e_404)
    if not e_33.StaffDetect or e_35 or e_404 == e_17 or not e_403(e_404) then return end
    for e_40, e_47 in ipairs(e_406) do
        if e_33[e_47] then e_33[e_47] = false if e_49[e_47] then pcall(function() e_49[e_47]:Set(false) end) end end
    end
    e_205()
    e_195()
    e_54("Staff", e_404.Name .. " is staff. Engine stopped.", "Warning")
    if e_33.StaffLeave then
        task.wait(0.5)
        e_17:Kick("Libra Hub: a staff member joined the server.")
    end
end
e_8.PlayerAdded:Connect(function(e_74) task.spawn(e_407, e_74) end)
task.spawn(function() for e_40, e_74 in ipairs(e_8:GetPlayers()) do e_407(e_74) end end)


task.spawn(function()
    while not e_35 do
        task.wait(55)
        if e_33.AntiAFK and e_16 then
            pcall(function()
                e_16:SendKeyEvent(true, Enum.KeyCode.F13, false, game)
                task.wait()
                e_16:SendKeyEvent(false, Enum.KeyCode.F13, false, game)
            end)
        end
    end
end)
e_17.Idled:Connect(function()
    if not e_33.AntiAFK or e_35 then return end
    pcall(function() e_13:CaptureController() e_13:ClickButton2(Vector2.new()) end)
end)


local e_408, e_409
local function e_410(e_411)
    if e_411 and not e_408 then
        e_408 = Instance.new("ScreenGui")
        e_408.Name = "LibraRoChess_Stats"
        e_408.ResetOnSpawn = false
        e_408.Parent = e_52
        e_409 = Instance.new("TextLabel")
        e_409.BackgroundColor3 = Color3.fromRGB(15, 15, 20)
        e_409.BackgroundTransparency = 0.35
        e_409.TextColor3 = Color3.fromRGB(255, 255, 255)
        e_409.Font = Enum.Font.GothamMedium
        e_409.TextSize = 13
        e_409.TextXAlignment = Enum.TextXAlignment.Left
        e_409.Size = UDim2.fromOffset(230, 118)
        e_409.Position = UDim2.new(1, -240, 0.3, 0)
        e_409.Parent = e_408
        local e_412 = Instance.new("UIPadding")
        e_412.PaddingLeft = UDim.new(0, 8)
        e_412.Parent = e_409
        Instance.new("UICorner", e_409).CornerRadius = UDim.new(0, 8)
    elseif not e_411 and e_408 then
        e_408:Destroy()
        e_408, e_409 = nil, nil
    end
end
e_37(function() e_410(false) end)
task.spawn(function()
    while not e_35 do
        task.wait(1)
        if e_409 then
            pcall(function()
                local e_61 = e_96()
                local e_413 = e_61 and e_61.profile or {}
                local e_414 = type(e_413.ratings) == "table" and e_413.ratings[e_33.TC]
                local e_415 = type(e_414) == "table" and (e_414.r or e_414.rating) or "?"
                e_409.Text = string.format("LIBRA Stats\nEval: %s  (depth %s)\nBest: %s\nRecord: %dW %dL %dD\nPuzzles: %d\nTokens: %s  Level: %s\nRating (%s): %s",
                    tostring(e_324.eval or "?"), tostring(e_324.depth or 0), tostring(e_324.best or "-"),
                    e_324.w, e_324.l, e_324.d, e_324.puzzles, tostring(e_377()),
                    e_413.xp and tostring(e_379(e_413.xp)) or "?", e_33.TC, tostring(e_415))
            end)
        end
    end
end)


local function e_416()
    local e_417, e_234 = pcall(function()
        return e_10:JSONDecode(game:HttpGet("https://games.roblox.com/v1/games/" .. game.PlaceId .. "/servers/Public?sortOrder=Asc&limit=100"))
    end)
    for e_40, e_418 in ipairs(e_417 and e_234 and e_234.data or {}) do
        if e_418.id ~= game.JobId and e_418.playing < e_418.maxPlayers then
            pcall(function() e_11:TeleportToPlaceInstance(game.PlaceId, e_418.id, e_17) end)
            return
        end
    end
    e_54("Servers", "No other server found.", "Warning")
end


local e_419 = nil
local function e_420()
    if not writefile then return end
    local e_421, e_141
    if e_33.RememberSettings then
        local e_422 = {}
        for e_47 in pairs(e_33) do table.insert(e_422, e_47) end
        table.sort(e_422)
        local e_357 = {}
        for e_40, e_47 in ipairs(e_422) do table.insert(e_357, e_47 .. "=" .. tostring(e_33[e_47])) end
        e_421, e_141 = table.concat(e_357, ";"), e_33
    else
        e_421, e_141 = "off", { RememberSettings = false }
    end
    if e_421 == e_419 then return end
    e_419 = e_421
    pcall(function() writefile(e_43, e_10:JSONEncode(e_141)) end)
end
task.spawn(function()
    while not e_35 do
        task.wait(1)
        if not e_35 then pcall(e_420) end
    end
end)

local e_423 = false
local function e_424()
    local e_425 = tostring(game.PlaceId) .. ":" .. tostring(game.JobId)
    if e_5.LIBRA_QUEUED_JOB_ROCHESS == e_425 then
        e_423 = true
        return true
    end
    if e_423 then return true end
    local e_426 = queue_on_teleport or (syn and syn.queue_on_teleport) or (fluxus and fluxus.queue_on_teleport)
    if not e_426 then
        e_54("Auto Re-execute", "Your executor has no queue_on_teleport.", "Warning")
        return false
    end
    local e_427
    if e_41 ~= "" then
        e_427 = 'loadstring(game:HttpGet("' .. e_41 .. '"))()'
    elseif e_42 then
        local e_428 = "="
        while string.find(e_42, "]" .. e_428 .. "]", 1, true) do e_428 = e_428 .. "=" end
        e_427 = "local genv = getgenv and getgenv() or _G "
            .. "genv.LIBRA_SRC_ROCHESS = [" .. e_428 .. "[\n" .. e_42 .. "]" .. e_428 .. "] "
            .. "local f = loadstring(genv.LIBRA_SRC_ROCHESS) if f then f() end"
    else
        e_54("Auto Re-execute", "Run the hub from the wrapper file or set SCRIPT_URL.", "Warning")
        return false
    end
    local e_429 = 'if not game:IsLoaded() then game.Loaded:Wait() end '
        .. 'if isfile and isfile("' .. e_44 .. '") and readfile("' .. e_44 .. '") == "0" then return end '
        .. e_427
    local e_45 = pcall(e_426, e_429)
    if e_45 then
        e_423 = true
        e_5.LIBRA_QUEUED_JOB_ROCHESS = e_425
    end
    return e_45
end

local function e_430()
    return string.format("Game client: %s\nEngine: %s\nRemotes: %s\nMove input: %s\nButtons: %s\nStockfish HTTP: %s",
        e_90.App and "Found" or "Missing (engine features off)",
        e_90.Bot and "Found" or "Missing",
        e_71.Action and "Found" or "Waiting",
        e_16 and "Yes" or "No input events",
        (firesignal and "firesignal") or (getconnections and "getconnections") or (e_16 and "clicks") or "No",
        e_22() and "Ready" or "HttpGet fallback")
end

local function e_431()
    local e_432 = {}
    local function e_433(e_131) table.insert(e_432, e_131) end
    e_433("PlaceId " .. tostring(game.PlaceId) .. "  JobId " .. tostring(game.JobId))
    e_433(e_430())
    e_433("Stockfish HTTP: " .. (e_22() and "request adapter found" or "game:HttpGet fallback")
        .. " | Last API status: " .. tostring(e_125 or "unknown"))
    e_433("Strength profile: Max Stockfish 19 NNUE at depth 18; provider estimate is about 2750 FIDE-equivalent, not an independent rating. Actual playing rating is UNRATED; no 95%+ accuracy guarantee.")
    pcall(function()
        local e_61 = e_96()
        local e_131 = e_61 and e_61.session
        if e_131 then
            e_433(string.format("Session: kind=%s over=%s plies=%s myColor=%s variant=%s supported=%s myTurn=%s",
                tostring(e_131.kind), tostring(e_131.over), tostring(type(e_131.ucis) == "table" and #e_131.ucis or "?"),
                tostring(e_131.myColor), tostring(e_131.variant), tostring(e_165(e_131)), tostring(e_168(e_131))))
        else
            e_433("Session: none")
        end
    end)
    e_433(string.format("Engine: eval=%s best=%s depth=%s source=%s guardian=%s promoHook=%s",
        tostring(e_324.eval or "?"), tostring(e_324.best or "-"), tostring(e_324.depth or 0), tostring(e_324.source or "?"),
        tostring(e_324.guardian or "Idle"), tostring(e_206 ~= nil)))
    e_433(string.format("Mode=%s Engine=%s Strength=%s Style=%s Guardian=%s Humanize=%s%% Delay=%s Think=%s Depth=%s",
        tostring(e_33.Mode), tostring(e_33.EngineBot), tostring(e_33.StrengthElo), tostring(e_33.PlayStyle), tostring(e_33.Guardian),
        tostring(e_33.Humanize), tostring(e_33.Delay), tostring(e_33.Think), tostring(e_33.Depth)))
    local e_272 = table.concat(e_432, "\n")
    print(e_272)
    local e_212 = setclipboard or toclipboard or (syn and syn.write_clipboard)
    if e_212 then pcall(e_212, e_272) e_54("Debug", "Debug info copied to the clipboard.", "Info")
    else e_54("Debug", "Debug info printed to the console (F9).", "Info") end
end


if e_35 then return end

local e_434 = "https://raw.githubusercontent.com/deividcomsono/Obsidian/refs/heads/main/Library.lua"
local e_435
local e_436, e_437 = pcall(function()
    local e_438 = game:HttpGet(e_434)
    local e_439, e_440 = loadstring(e_438)
    assert(type(e_439) == "function", e_440 or "Obsidian source did not compile")
    return e_439()
end)
if e_436 then e_435 = e_437 end
if type(e_435) ~= "table" or type(e_435.CreateWindow) ~= "function" then
    warn("[Libra] Obsidian UI failed to load: " .. tostring(e_437))
    return
end


e_435.Scheme.BackgroundColor = Color3.fromRGB(17, 18, 22)
e_435.Scheme.MainColor = Color3.fromRGB(24, 25, 30)
e_435.Scheme.AccentColor = Color3.fromRGB(168, 255, 96)
e_435.Scheme.OutlineColor = Color3.fromRGB(48, 51, 58)
e_435.Scheme.FontColor = Color3.fromRGB(240, 242, 245)
e_435.Scheme.Font = Font.fromEnum(Enum.Font.Gotham)
e_435.ShowCustomCursor = false
e_435.ForceCheckbox = false
e_435.ShowToggleFrameInKeybinds = true

local e_441 = e_435:CreateWindow({
    Title = "Libra | RoChess",
    Footer = "Chess assistant",
    Size = UDim2.fromOffset(720, 600),
    Center = true,
    AutoShow = true,
    ToggleKeybind = Enum.KeyCode.RightShift,
    NotifySide = "Right",
    Resizable = true,
    MobileButtonsSide = "Right",
    ShowCustomCursor = false,
    Font = Enum.Font.Gotham,
})

e_37(function()
    pcall(function() e_435:Unload() end)
end)

e_53 = function(e_442, e_443, e_444)
    local e_144 = (e_443 and e_443 ~= "") and tostring(e_443) or ""
    local e_45, e_445 = pcall(function()
        e_435:Notify({
            Title = tostring(e_442 or "Libra"),
            Description = e_144,
            Time = 4,
        })
    end)
    if not e_45 then warn("[Libra] Notification error: " .. tostring(e_445)) end
end

local e_446 = {}
local function e_447(e_86, e_448)
    local e_449 = e_441:AddTab(e_86, e_448)
    local e_384 = e_449:AddLeftGroupbox(e_86 .. " controls")
    e_446[e_86] = { Tab = e_449, Group = e_384 }
    return e_384
end

local function e_450(e_451, e_442)
    return e_451:AddLabel({
        Text = tostring(e_442),
        DoesWrap = true,
        Size = 18,
    })
end

local function e_452(e_451, e_442)
    e_451:AddDivider()
    return e_451:AddLabel({
        Text = tostring(e_442),
        DoesWrap = true,
        Size = 14,
    })
end


local function e_453(e_451, e_454, e_442, e_455, e_456)
    local e_457 = false
    local e_458 = e_451:AddToggle("Libra_" .. e_454, {
        Text = tostring(e_442),
        Tooltip = e_455 and tostring(e_455) or nil,
        Default = e_33[e_454] and true or false,
        Callback = function(e_21)
            e_33[e_454] = e_21 and true or false
            if not e_457 and e_456 then
                task.spawn(function() pcall(e_456, e_33[e_454]) end)
            end
        end,
    })

    local e_459 = { Control = e_458 }
    function e_459:Set(e_21, e_460)
        local e_461 = e_21 and true or false
        e_33[e_454] = e_461
        e_457 = true
        pcall(function() e_458:SetValue(e_461) end)
        e_457 = false
        if not e_460 and e_456 then
            task.spawn(function() pcall(e_456, e_461) end)
        end
    end
    e_49[e_454] = e_459
    return e_459
end

local function e_462(e_463, e_21)
    for e_40, e_464 in ipairs(e_463) do
        if e_464.value == e_21 then return e_464 end
    end
    if type(e_21) == "number" then
        local e_465, e_466
        for e_40, e_464 in ipairs(e_463) do
            if type(e_464.value) == "number" then
                local e_467 = math.abs(e_464.value - e_21)
                if not e_466 or e_467 < e_466 then
                    e_465, e_466 = e_464, e_467
                end
            end
        end
        return e_465
    end
    return e_463[1]
end


local function e_468(e_451, e_454, e_442, e_463, e_456)
    local e_469 = {}
    local e_470 = {}
    for e_40, e_464 in ipairs(e_463) do
        local e_399 = tostring(e_464.label)
        table.insert(e_469, e_399)
        e_470[e_399] = e_464.value
    end

    local e_471 = e_462(e_463, e_33[e_454]) or e_463[1]
    if not e_471 then return nil end
    local e_457 = false
    local e_458 = e_451:AddDropdown("Libra_" .. e_454, {
        Text = tostring(e_442),
        Values = e_469,
        Default = tostring(e_471.label),
        Multi = false,
        Searchable = #e_469 > 8,
        Callback = function(e_472)
            if e_470[e_472] == nil then return end
            local e_473 = e_470[e_472]
            e_33[e_454] = e_473
            if not e_457 and e_456 then
                task.spawn(function() pcall(e_456, e_473) end)
            end
        end,
    })

    local e_459 = { Control = e_458 }
    function e_459:Set(e_21, e_460)
        local e_464 = e_462(e_463, e_21) or e_463[1]
        if not e_464 then return end
        e_33[e_454] = e_464.value
        e_457 = true
        pcall(function() e_458:SetValue(tostring(e_464.label)) end)
        e_457 = false
        if not e_460 and e_456 then
            task.spawn(function() pcall(e_456, e_464.value) end)
        end
    end
    e_50[e_454] = e_459
    return e_459
end


local function e_474(e_451, e_454, e_442, e_475, e_476, e_456)
    if type(e_475) ~= "table" or #e_475 == 0 then return nil end
    local e_477, e_478 = e_475[1], e_475[#e_475]

    local function e_479(e_480)
        local e_481 = tonumber(e_480) or tonumber(e_33[e_454]) or e_477
        local e_111, e_482 = e_475[1], math.huge
        for e_40, e_25 in ipairs(e_475) do
            local e_467 = math.abs(e_25 - e_481)
            if e_467 < e_482 then
                e_111, e_482 = e_25, e_467
            end
        end
        return e_111
    end

    local e_471 = e_479(e_33[e_454])
    local e_457 = false
    local e_458
    e_458 = e_451:AddSlider("Libra_" .. e_454, {
        Text = tostring(e_442),
        Default = e_471,
        Min = e_477,
        Max = e_478,
        Rounding = 0,
        Suffix = e_476 or "",
        Callback = function(e_483)
            if e_457 then return end
            local e_296 = e_479(e_483)
            e_33[e_454] = e_296
            if e_296 ~= e_483 then
                e_457 = true
                pcall(function() e_458:SetValue(e_296) end)
                e_457 = false
            end
            if e_456 then
                task.spawn(function() pcall(e_456, e_296) end)
            end
        end,
    })

    local e_459 = { Control = e_458 }
    function e_459:Set(e_21, e_460)
        local e_296 = e_479(e_21)
        e_33[e_454] = e_296
        e_457 = true
        pcall(function() e_458:SetValue(e_296) end)
        e_457 = false
        if not e_460 and e_456 then
            task.spawn(function() pcall(e_456, e_296) end)
        end
    end
    e_51[e_454] = e_459
    return e_459
end

local function e_484(e_451, e_442, e_455, e_456)
    local e_272 = e_455 and e_455 ~= "" and (tostring(e_442) .. "  |  " .. tostring(e_455)) or tostring(e_442)
    return e_451:AddButton({
        Text = e_272,
        Func = function()
            if e_456 then task.spawn(function() pcall(e_456) end) end
        end,
    })
end

local function e_485(e_451, e_442, e_486)
    local e_399 = e_451:AddLabel({
        Text = tostring(e_442) .. "\n" .. tostring(e_486 or ""),
        DoesWrap = true,
    })
    local e_459 = {}
    function e_459:SetDesc(e_21)
        e_399:SetText(tostring(e_442) .. "\n" .. tostring(e_21))
    end
    function e_459:SetText(e_21)
        e_399:SetText(tostring(e_21))
    end
    e_459:SetDesc(e_486 or "")
    return e_459
end

local function e_487(e_451, e_442, e_488, e_456)
    return e_451:AddInput("Libra_" .. tostring(e_442):gsub("%W", ""), {
        Text = tostring(e_442),
        Placeholder = tostring(e_488 or ""),
        Default = "",
        Numeric = false,
        Finished = true,
        Callback = function(e_21)
            if e_456 then task.spawn(function() pcall(e_456, e_21) end) end
        end,
    })
end


local e_489
local function e_490(e_491)
    return e_491 == "Blatant" and "Blatant: instant best moves every time."
        or "Legit: human timing, mostly top moves."
end
local function e_492(e_491)
    local e_74 = e_34[e_491]
    if not e_74 then return end
    e_33.Mode = e_491
    for e_47, e_48 in pairs(e_74) do
        e_33[e_47] = e_48
        if e_50[e_47] then pcall(function() e_50[e_47]:Set(e_48, true) end)
        elseif e_51[e_47] then pcall(function() e_51[e_47]:Set(e_48, true) end)
        elseif e_49[e_47] then pcall(function() e_49[e_47]:Set(e_48, true) end) end
    end
    if e_489 then pcall(function() e_489:SetDesc(e_490(e_491)) end) end
    e_54("Mode", e_491 .. " applied.", e_491 == "Legit" and "Success" or "Warning")
end

local e_493 = { "AutoQueue", "BotFarm", "AutoNext", "AutoSprint" }
local function e_494(e_47)
    for e_40, e_495 in ipairs(e_493) do
        if e_495 ~= e_47 and e_33[e_495] then
            e_33[e_495] = false
            if e_49[e_495] then pcall(function() e_49[e_495]:Set(false, true) end) end
        end
    end
end
local function e_496(e_451, e_20, e_442, e_455)
    return e_453(e_451, e_20, e_442, e_455, function(e_21)
        if e_21 then e_494(e_20) end
    end)
end

local e_497 = { Notifs = true, AntiAFK = true, Book = true, AutoQueen = true, Panic = true, StaffDetect = true,
    HumanDelay = true, StaffLeave = true, RememberSettings = true, AutoReexec = true }
local function e_498(e_499)
    for e_20, e_21 in pairs(e_33) do
        if type(e_21) == "boolean" and e_21 and not e_497[e_20] and e_49[e_20] then
            e_33[e_20] = false
            pcall(function() e_49[e_20]:Set(false, true) end)
        end
    end
    e_205()
    e_195()
    e_410(false)
    if not e_499 then e_54("Panic", "Optional features are off.", "Warning") end
end

unload = function()
    if e_35 then return end
    pcall(e_498, true)
    pcall(function() if writefile then writefile(e_44, "0") end end)
    e_39()
end


local function e_500(e_85, e_476)
    local e_166 = {}
    for e_40, e_21 in ipairs(e_85) do
        table.insert(e_166, { label = tostring(e_21) .. (e_476 or ""), value = e_21 })
    end
    return e_166
end
local e_501 = {
    Delay = e_500({ 0, 0.05, 0.1, 0.25, 0.5, 1, 2 }, "s"),
    Think = e_500({ 0.2, 0.5, 1, 1.5, 2, 3, 6 }, "s"),
    MinThink = e_500({ 0, 0.3, 0.8, 1.5, 3, 5 }, "s"),
    MaxThink = e_500({ 3, 6, 12, 20, 40 }, "s"),
    PanicSec = e_500({ 5, 10, 20, 30, 60 }, "s"),
    DrawAt = e_500({ 0.5, 1, 1.5, 2, 3, 5, 9 }, " pawns"),
    ReviewTime = e_500({ 0.05, 0.15, 0.3, 0.6, 1 }, "s"),
    PuzzleDelay = e_500({ 0, 0.5, 1, 2.5, 5, 10 }, "s"),
    PuzzleThink = e_500({ 0.3, 0.7, 1.5, 3, 6 }, "s"),
    FarmWait = e_500({ 0, 0.5, 1, 2, 4, 8, 15 }, "s"),
}
local e_502, e_503, e_504 = {}, {}, {}
for e_40, e_505 in ipairs(e_63) do table.insert(e_502, { label = e_505, value = e_505 }) end
for e_40, e_506 in ipairs(e_64) do table.insert(e_503, { label = e_506[2], value = e_506[1] }) end
for e_40, e_507 in ipairs(e_66) do table.insert(e_504, { label = e_507[2], value = e_507[1] }) end
local e_508 = {
    { label = "White", value = "White" }, { label = "Black", value = "Black" }, { label = "Random", value = "Random" },
}
local e_509 = { { label = "Legit", value = "Legit" }, { label = "Blatant", value = "Blatant" } }


local e_510 = e_447("Engine", "cpu")
e_450(e_510, "Libra Engine")
e_452(e_510, "Mode")
e_468(e_510, "Mode", "Mode", e_509, e_492)
e_468(e_510, "Delay", "Action Delay", e_501.Delay)
e_489 = e_485(e_510, "Current Mode", e_490(e_33.Mode))
e_452(e_510, "Engine Selection")
e_468(e_510, "EngineBot", "Move Engine", {
    { label = "Libra Local", value = "Libra" },
    { label = "Stockfish API", value = "Stockfish" },
})
e_453(e_510, "AutoMove", "Auto Move", "Uses the selected engine and verified game move callback")
e_468(e_510, "Think", "Think Time", e_501.Think)
e_452(e_510, "Playing Style")
local e_511 = {
    { label = "Gotham", value = "Gotham" },
    { label = "Hikaru", value = "Hikaru" },
    { label = "Rapport", value = "Rapport" },
    { label = "Sindarov", value = "Sindarov" },
    { label = "Gukesh", value = "Gukesh" },
    { label = "Magnus", value = "Magnus" },
}
local e_512
e_468(e_510, "PlayStyle", "Play Style", e_511, function(e_21)
    local e_221 = e_216[e_21] or e_216.Magnus
    if e_512 then e_512:SetDesc(e_221.desc) end
end)
e_512 = e_485(e_510, "Style Profile", e_218().desc)
e_453(e_510, "Guardian", "Libra Guardian Engine", "Runs a second local search, checks legal moves and screens immediate mating blunders")
local e_513 = {}
for e_514 = 1, 30 do table.insert(e_513, e_514) end
e_474(e_510, "Depth", "Libra Max Depth", e_513, " plies")
local e_515 = {}
for e_21 = 0, 100, 5 do table.insert(e_515, e_21) end
e_474(e_510, "Humanize", "Humanize", e_515, "%")
e_468(e_510, "StrengthElo", "Strength Profile", {
    { label = "1 — random legal moves", value = 1 },
    { label = "500 profile (unrated)", value = 500 },
    { label = "700 profile (unrated)", value = 700 },
    { label = "1240 profile (unrated)", value = 1240 },
    { label = "1350 profile (unrated)", value = 1350 },
    { label = "1600 profile (unrated)", value = 1600 },
    { label = "MAX — Stockfish 19 NNUE depth 18; provider estimate ~2750, actual unrated", value = 2800 },
})
e_452(e_510, "Position Evaluation")
local e_516 = e_485(e_510, "Live Evaluation", "Waiting for a position...")
e_453(e_510, "EvalIndicator", "Evaluation Indicator", "Shows White-perspective score, best move and search depth")
e_453(e_510, "Book", "Opening Book", "Instant natural moves in the opening")
e_453(e_510, "AutoQueen", "Auto Promote", "Always promotes to a queen")
e_452(e_510, "Human Play")
e_453(e_510, "HumanDelay", "Human Timing", "Thinks like a human on the clock")
e_468(e_510, "MinThink", "Min Think", e_501.MinThink)
e_468(e_510, "MaxThink", "Max Think", e_501.MaxThink)
e_453(e_510, "Panic", "Clock Panic", "Moves instantly when time is low")
e_468(e_510, "PanicSec", "Panic Seconds", e_501.PanicSec)
e_485(e_510, "Strength / accuracy note", "1 is random legal-move mode. The maximum profile uses Stockfish 19 NNUE at depth 18 with a 100ms request cap; its provider advertises approximately 2750 FIDE-equivalent, not an independently tested rating. Greater depth and thinking time require provider support. The actual rating is unrated. The Stockfish Online fallback is capped at depth 15 and has no verified rating. On the maximum profile, Libra will not show or auto-play a local-engine fallback on the current position when both Stockfish services fail; it waits and retries. No engine can guarantee 95%+ accuracy in every game. The review percentage is a local-engine estimate, not an official platform score. Multi-arrows always include the chosen primary move and only include other evaluated lines within 0.70 pawns of its score; positions without cached MultiPV may show fewer arrows.")
e_485(e_510, "Tip", "Right Shift opens or hides the Libra window.")
e_452(e_510, "Visuals")
e_453(e_510, "BestArrow", "Best Move Arrow", "Draws the engine's single best move", function(e_21)
    if not e_21 then e_187(e_184, nil) end
end)
e_453(e_510, "MultiArrow", "Multi-Arrow (up to 5 lines)", "Always shows the primary engine move; other evaluated lines appear only within 0.70 pawns of its score", function(e_21)
    if not e_21 then e_532.Draw({}, true) end
end)
e_453(e_510, "ThreatArrow", "Threat Arrow", "Shows what your opponent threatens", function(e_21)
    if not e_21 then e_187(e_185, nil) end
end)
e_453(e_510, "EvalBar", "Eval Bar", "Who's winning and by how much", function(e_21)
    if not e_21 then e_195() end
end)
e_453(e_510, "Everywhere", "Engine Everywhere", "Also in puzzles, spectating, analysis")

local e_517 = e_447("Games", "swords")
e_450(e_517, "Games")
e_452(e_517, "Matchmaking")
e_496(e_517, "AutoQueue", "Auto Queue", "Joins rated games back to back")
e_468(e_517, "TC", "Time Control", e_502)
e_453(e_517, "AutoRematch", "Auto Rematch", "Asks for and accepts rematches")
e_453(e_517, "AutoChallenge", "Auto Accept Challenges", "Accepts every challenge")
e_453(e_517, "SmartDraw", "Smart Draws", "Takes draws losing, refuses winning")
e_468(e_517, "DrawAt", "Accept Draw Below", e_501.DrawAt)
e_452(e_517, "Review")
e_468(e_517, "ReviewTime", "Review Time", e_501.ReviewTime)
local e_518
e_484(e_517, "Review Last Game", "Accuracy, blunders and mistakes", function()
    e_383(e_518)
end)
e_518 = e_485(e_517, "Review", "Finish a game, then press Review.")

local e_519 = e_447("Puzzles", "puzzle")
e_450(e_519, "Puzzles")
e_452(e_519, "Puzzles")
e_453(e_519, "AutoSolve", "Auto Solve Puzzles", "Plays every puzzle move for you")
e_496(e_519, "AutoNext", "Auto Next Puzzle", "Opens the next puzzle when done")
e_468(e_519, "PuzzleDelay", "Puzzle Delay", e_501.PuzzleDelay)
e_468(e_519, "PuzzleThink", "Puzzle Think Time", e_501.PuzzleThink)
e_452(e_519, "Sprint")
e_496(e_519, "AutoSprint", "Auto Puzzle Sprint", "Starts and solves Sprint runs")
e_485(e_519, "Sprint Mode", "Uses the mode picked in Sprint.")

local e_520 = e_447("Bots", "bot")
e_450(e_520, "Bots")
e_452(e_520, "Bot Farm")
e_496(e_520, "BotFarm", "Bot Farm", "Starts another selected game after the previous bot game ends")
e_468(e_520, "BotId", "Opponent Bot", e_503)
e_468(e_520, "BotColor", "Play As", e_508)
e_468(e_520, "FarmWait", "Farm Wait", e_501.FarmWait)

local e_521 = e_447("Rewards", "gift")
e_450(e_521, "Rewards")
e_452(e_521, "Crates")
e_453(e_521, "AutoCrate", "Auto Open Crates", "Opens a crate whenever you can")
e_468(e_521, "Crate", "Crate", e_504)
e_452(e_521, "Codes")
local e_522 = ""
e_487(e_521, "Code", "Enter code", function(e_21)
    e_522 = tostring(e_21)
end)
e_484(e_521, "Redeem Code", "Redeems the code you entered", function()
    if e_522 == "" then return end
    local e_78 = e_98({ type = "redeemCode", code = e_522 })
    if type(e_78) == "table" and e_78.ok then
        e_54("Code", "Redeemed " .. tostring(e_78.code or e_522) .. "!", "Success")
    else
        e_54("Code", type(e_78) == "table" and tostring(e_78.reason or e_78.msg or "Didn't work.") or "No answer.", "Warning")
    end
end)
e_452(e_521, "Learn")
e_484(e_521, "Complete All Lessons", "Marks every Learn lesson as done", function()
    e_54("Learn", "Marking " .. #e_65 .. " lessons...", "Info")
    for e_40, e_523 in ipairs(e_65) do
        if e_35 then return end
        e_98({ type = "learnDone", id = e_523 })
        task.wait(e_57(0.15))
    end
    e_54("Learn", "All lessons marked done.", "Success")
end)

local e_524 = e_447("Settings", "settings")
e_450(e_524, "Settings")
e_452(e_524, "View")
e_453(e_524, "StatsHUD", "Stats HUD", "Eval, record and tokens on screen", function(e_21)
    e_410(e_21)
end)
e_452(e_524, "Safety")
e_453(e_524, "StaffDetect", "Staff Detector", "Warns you and stops the engine")
e_453(e_524, "StaffLeave", "Leave On Staff", "Leaves the server when staff join")
e_452(e_524, "Script")
e_453(e_524, "RememberSettings", "Remember Settings", "Keeps settings between sessions", function(e_525)
    if e_525 and not (writefile and readfile) then
        e_54("Remember Settings", "This executor cannot save files.", "Warning")
        if e_49.RememberSettings then e_49.RememberSettings:Set(false, true) end
        return
    end
    e_419 = nil
    e_420()
    e_54("Remember Settings", e_525 and "Settings will be remembered." or "Settings will not be remembered.", "Info")
end)
e_453(e_524, "AutoReexec", "Auto Re-execute", "Runs Libra again after a teleport", function(e_525)
    pcall(function() if writefile then writefile(e_44, e_525 and "1" or "0") end end)
    if e_525 then e_424() end
end)
e_453(e_524, "AntiAFK", "Anti AFK", "Stops the idle kick")
e_453(e_524, "Notifs", "Notifications", "Shows Libra notifications")
e_452(e_524, "Tools")
e_484(e_524, "Panic", "Turns optional features off", function() e_498() end)
e_484(e_524, "Copy Debug Info", "Copies the current support report", e_431)
e_484(e_524, "Hide Menu", "Right Shift also toggles visibility", function()
    pcall(function() e_435:Toggle(false) end)
end)
e_484(e_524, "Rejoin Server", nil, function()
    pcall(e_420)
    e_11:TeleportToPlaceInstance(game.PlaceId, game.JobId, e_17)
end)
e_484(e_524, "Server Hop", "Joins a different server", function()
    pcall(e_420)
    e_416()
end)
e_484(e_524, "Unload UI", "Stops the script and closes the menu", function()
    unload()
end)
e_452(e_524, "Your executor")
local e_526 = e_485(e_524, "Support", e_430())
task.spawn(function()
    while not e_35 do
        task.wait(5)
        e_72()
        pcall(function() e_526:SetDesc(e_430()) end)
    end
end)

local e_527 = e_485(e_510, "Engine Status", "Waiting for engine data...")
task.spawn(function()
    while not e_35 do
        pcall(function()
            local e_528
            if e_324.searching then
                e_528 = "Analyzing current position...\nPrevious evaluation is cleared until this search completes."
            elseif e_324.whiteCp ~= nil or e_324.mateWhite ~= nil or e_324.eval == "Checkmate" then
                local e_529
                if e_324.mateWhite then
                    e_529 = (e_324.mateWhite > 0 and "White forced mate" or "Black forced mate")
                        .. " in " .. tostring(math.abs(e_324.mateWhite))
                elseif e_324.eval == "Checkmate" then
                    e_529 = "Checkmate"
                else
                    e_529 = math.abs(e_324.whiteCp) < 8 and "Approximately equal"
                        or (e_324.whiteCp > 0 and "White advantage" or "Black advantage")
                end
                local e_530 = e_324.mateWhite and "Win estimate: mate detected"
                    or string.format("White win estimate: %.0f%%", e_155(e_324.whiteCp or 0))
                local e_574 = tostring(e_324.source or "")
                local e_573
                if e_574:find("Stockfish 19 NNUE API", 1, true) then
                    local e_577 = tonumber(e_324.depth) or 0
                    if e_577 >= 18 then
                        e_573 = "Stockfish 19 NNUE / depth 18; provider estimate ~2750 (100ms cap); actual rating unrated"
                    else
                        e_573 = "Stockfish 19 NNUE / depth " .. tostring(e_577) .. "; no rating estimate for this depth; actual rating unrated"
                    end
                elseif e_574:find("Stockfish Online", 1, true) then
                    e_573 = "Stockfish Online fallback / depth <=15; actual rating unrated"
                elseif e_574:find("Libra Local", 1, true) then
                    e_573 = "Libra Local fallback; actual rating unrated"
                else
                    e_573 = "Requested max profile; actual rating unrated"
                end
                e_528 = string.format(
                    "Eval (White POV): %s\n%s\n%s\nBest: %s | Depth: %d\nEngine: %s\nProfile: %s\nStyle: %s | Guardian: %s | MultiPV: %d",
                    tostring(e_324.eval or "?"), e_529, e_530,
                    tostring(e_324.best or "-"), tonumber(e_324.depth) or 0,
                    tostring(e_324.source or "Unknown"), e_573, tostring(e_33.PlayStyle), tostring(e_324.guardian or "Idle"),
                    tonumber(e_532.drawn) or 0)
            else
                e_528 = tostring(e_324.status or "Waiting for a position")
            end
            e_516:SetDesc(e_528)
            e_527:SetDesc(string.format("%s\nBest: %s | Depth: %d\nStyle: %s | Guardian: %s\nRecord: %dW %dL %dD",
                tostring(e_324.status or "Idle"), tostring(e_324.best or "-"), tonumber(e_324.depth) or 0,
                tostring(e_33.PlayStyle), tostring(e_324.guardian or "Idle"), e_324.w, e_324.l, e_324.d))
        end)
        task.wait(0.35)
    end
end)

if e_33.StatsHUD then e_410(true) end
if e_33.AutoReexec then task.spawn(e_424) end

if not e_90.App or not e_90.Bot then
    e_54("Libra", "Engine features need getgc or require. Other available features remain loaded.", "Warning")
end
e_54("Libra", "Loaded in " .. tostring(e_33.Mode) .. " mode. Right Shift toggles the Obsidian menu.", "Success")
]=]
e_1.LIBRA_SRC_ROCHESS = e_2
local e_3, e_4 = loadstring(e_2)
if not e_3 then warn("Libra Hub failed to load: " .. tostring(e_4)) return end
e_3()
