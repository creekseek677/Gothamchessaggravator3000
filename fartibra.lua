                                                            
                                           

local genv = getgenv and getgenv() or _G
local SRC = [=[
    
                                                  
                                                            

                             
                                                                                                 
                                                                                              
                                                                                                 
                                                                                                 
                                                                                              
                                                                                                    
                                         
                                                                                                  
                                          

                                       
  

local genv = getgenv and getgenv() or _G
local MY_TOKEN = {}
genv.LIBRA_TOKEN_ROCHESS = MY_TOKEN
local function superseded() return genv.LIBRA_TOKEN_ROCHESS ~= MY_TOKEN end

                                                                         
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")
local TeleportService = game:GetService("TeleportService")
local GuiService = game:GetService("GuiService")
local VirtualUser = game:GetService("VirtualUser")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local VIM
pcall(function() VIM = game:GetService("VirtualInputManager") end)
local LocalPlayer = Players.LocalPlayer

                                                                                         
local StockfishHttpRequest = type(genv.request) == "function" and genv.request or nil
if not StockfishHttpRequest and type(genv.http_request) == "function" then
    StockfishHttpRequest = genv.http_request
end
if not StockfishHttpRequest and type(syn) == "table" and type(syn.request) == "function" then
    StockfishHttpRequest = syn.request
end

local Chess = ReplicatedStorage:WaitForChild("Chess", 30)
local ChessClient = ReplicatedStorage:WaitForChild("ChessClient", 30)

                                                                                            
local S = {
    Mode = "Legit", Delay = 0.1,
             
    AutoMove = true, Think = 1.0, Depth = 30, Book = true, AutoQueen = true,
    EngineBot = "Libra", StrengthElo = 1600,
                 
    HumanDelay = true, Humanize = 15, MinThink = 0.8, MaxThink = 12,
    Panic = true, PanicSec = 10,
              
    BestArrow = false, ThreatArrow = false, EvalBar = false, EvalIndicator = true, Everywhere = false,
            
    AutoQueue = false, TC = "3+2", AutoRematch = false, AutoChallenge = false, SmartDraw = false, DrawAt = 3,
    ReviewTime = 0.15,
              
    AutoSolve = false, AutoNext = false, AutoSprint = false, PuzzleDelay = 2.5, PuzzleThink = 1.5,
           
    BotFarm = false, BotId = "pebble", BotColor = "White", FarmWait = 4,
              
    AutoCrate = false, Crate = "board",
           
    StaffDetect = true, StaffLeave = false, StatsHUD = false, AntiAFK = true, Notifs = true,
             
    RememberSettings = false, AutoReexec = false,
}
local PRESETS = {
    Legit = { Delay = 0.1, HumanDelay = true, Humanize = 15, MinThink = 0.8, MaxThink = 12, Think = 1.0,
        PuzzleDelay = 2.5, DrawAt = 3, StaffLeave = false, FarmWait = 4 },
    Blatant = { Delay = 0, HumanDelay = false, Humanize = 0, MinThink = 0, MaxThink = 12, Think = 1.5,
        PuzzleDelay = 0, DrawAt = 1.5, StaffLeave = true, FarmWait = 0.5 },
}
local UNLOADED = false
local CLEANUPS = {}
local function onUnload(f) table.insert(CLEANUPS, f) end
local function shutdown()
    if UNLOADED then return end
    UNLOADED = true
    for _, f in ipairs(CLEANUPS) do pcall(f) end
end
                                                                             
task.spawn(function()
    while not UNLOADED do
        task.wait(0.5)
        if superseded() then shutdown() end
    end
end)

local SCRIPT_URL = ""
local SELF_SOURCE = genv.LIBRA_SRC_ROCHESS
if type(SELF_SOURCE) ~= "string" then SELF_SOURCE = nil end
local SETTINGS_FILE = "libra_hub_130878180532794.json"
local REEXEC_FILE = "libra_reexec_130878180532794.txt"
do
    if readfile and isfile and isfile(SETTINGS_FILE) then
        local ok, saved = pcall(function() return HttpService:JSONDecode(readfile(SETTINGS_FILE)) end)
        if ok and type(saved) == "table" and saved.RememberSettings == true then
            for k, v in pairs(saved) do
                if S[k] ~= nil and type(S[k]) == type(v) then S[k] = v end
            end
        end
    end
    if readfile and isfile and isfile(REEXEC_FILE) then
        local ok, v = pcall(readfile, REEXEC_FILE)
        if ok and v == "1" then S.AutoReexec = true end
    end
end

local toggles, cycles, sliders = {}, {}, {}
local guiParent
pcall(function() guiParent = (gethui and gethui()) or game:GetService("CoreGui") end)
guiParent = guiParent or LocalPlayer:WaitForChild("PlayerGui")
local notifyFn
local function notify(t, c, k) if S.Notifs and notifyFn then notifyFn(t, c, k) end end
local function pace(floor) return math.max(floor or 0.05, S.Delay) end
local function legit() return S.Mode == "Legit" end
local function jitter(a, b) return a + math.random() * (b - a) end

                                                                                                                
local TCS = { "1+0", "1+1", "2+1", "3+0", "3+2", "5+0", "10+0", "15+10", "30+0" }
local BOTS = {
    { "pebble", "Pebble 250" }, { "milo", "Milo 400" }, { "poppy", "Poppy 500" }, { "clara", "Clara 600" },
    { "benny", "Benny 700" }, { "jasper", "Jasper 800" }, { "ivy", "Ivy 900" }, { "nova", "Nova 1000" },
    { "felix", "Felix 1100" }, { "atlas", "Atlas 1200" }, { "vega", "Vega 1400" }, { "marco", "Marco 1500" },
    { "orion", "Orion 1600" }, { "sable", "Sable 1700" }, { "titan", "Titan 1800" }, { "hector", "Hector 1900" },
    { "maximus", "Maximus 2000" }, { "zenith", "Zenith 2100" }, { "apex", "Apex 2200" }, { "vortex", "Vortex 2800" },
}
local LESSONS = {
    "castling", "enpassant", "promotion", "escape", "draws", "values", "fork", "pin", "skewer", "discovered",
    "hanging", "deflection", "doublecheck", "tactics_test", "backrank", "smothered", "ladder", "queenmate",
    "rookmate", "scholars", "anastasia", "arabian", "matein2", "principles", "italian", "queensgambit", "london",
    "sicilian", "carokann", "stopscholar", "passedpawn", "kingpawn", "opposition", "rookending",
    "rook", "bishop", "queen", "king", "knight", "pawn", "capture", "check", "mate",
}
local CRATES = {
    { "christmas", "Christmas" }, { "board", "Boards" }, { "background", "Backgrounds" }, { "pieces", "Piece Colours" },
    { "design", "Piece Designs" }, { "accessory", "Accessories" }, { "effect", "Effects" },
}
local CRATE_PRICE = 10
local START_FEN = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
local ADMINS = { [8839297805] = true, [573649346] = true, [9802464822] = true }
local PROMO = { q = 5, r = 4, b = 3, n = 2 }

                                                                                                                
local Net = {}
local function bindNet()
    if Net.Action and Net.Action.Parent then return true end
    local id = Chess and Chess:GetAttribute("BuildId")
    if type(id) ~= "string" then return false end
    local p = string.split(id, ":")
    local folder = Chess:FindFirstChild(p[1] or "")
    if not folder then return false end
    Net.Action = folder:FindFirstChild(p[2] or "")
    Net.Event = folder:FindFirstChild(p[3] or "")
    Net.Request = folder:FindFirstChild(p[4] or "")
    return Net.Action ~= nil
end
do
    local t = os.clock()
    while not bindNet() and os.clock() - t < 15 do task.wait(0.25) end
end

                                                                                             
local function tryRequire(inst)
    if not inst then return nil end
    local result, done = nil, false
    task.spawn(function()
        local ok, m = pcall(require, inst)
        if ok then result = m end
        done = true
    end)
    local t = os.clock()
    while not done and os.clock() - t < 6 do task.wait(0.05) end
    return result
end
local function isFn(t, k) return type(rawget(t, k)) == "function" end
local function gcScan(preds)
    local found = {}
    if type(getgc) ~= "function" then return found end
    local ok, list = pcall(getgc, true)
    if not ok or type(list) ~= "table" then return found end
    for _, v in ipairs(list) do
        if type(v) == "table" then
            for name, pred in pairs(preds) do
                if not found[name] then
                    local okP, hit = pcall(pred, v)
                    if okP and hit then found[name] = v end
                end
            end
        end
    end
    return found
end

local M = {}
do
    local gc = gcScan({
        App = function(t) return isFn(t, "commitMove") and isFn(t, "startBotGame") and isFn(t, "send") end,
        Bot = function(t) return isFn(t, "analyse") and isFn(t, "bookMove") and isFn(t, "clearTT") end,
        Engine = function(t) return isFn(t, "algToIndex64") and isFn(t, "loadFen") and rawget(t, "START_FEN") ~= nil end,
    })
    M.App = gc.App
    M.Bot = tryRequire(Chess and Chess:FindFirstChild("Bot")) or gc.Bot
    M.Engine = tryRequire(Chess and Chess:FindFirstChild("Engine")) or gc.Engine
    if not M.App and ChessClient then
        local a = tryRequire(ChessClient:FindFirstChild("App"))
        if type(a) == "table" then
            local t = os.clock()
            while not (a.board or a.session) and os.clock() - t < 4 do task.wait(0.1) end
            if a.board or a.session then M.App = a end
        end
    end
                                              
    local Cos = tryRequire(Chess and Chess:FindFirstChild("Cosmetics"))
    if type(Cos) == "table" and type(Cos.CRATES) == "table" and #Cos.CRATES > 0 then
        local list = {}
        for _, c in ipairs(Cos.CRATES) do
            if type(c) == "table" and c.id then table.insert(list, { tostring(c.id), tostring(c.name or c.id) }) end
        end
        if #list > 0 then CRATES = list end
        CRATE_PRICE = tonumber(Cos.CRATE_PRICE) or CRATE_PRICE
    end
    local Courses = tryRequire(Chess and Chess:FindFirstChild("Courses"))
    if type(Courses) == "table" then
        local seen, list = {}, {}
        for _, c in ipairs(Courses) do
            for _, l in ipairs(type(c) == "table" and c.lessons or {}) do
                if type(l) == "table" and l.id and not seen[l.id] then seen[l.id] = true table.insert(list, l.id) end
            end
        end
        for _, id in ipairs(LESSONS) do if not seen[id] then seen[id] = true table.insert(list, id) end end
        LESSONS = list
    end
    if M.Engine and type(M.Engine.START_FEN) == "string" then START_FEN = M.Engine.START_FEN end
end
local function App() return M.App end

                                                                                
local function send(t)
    if type(t) ~= "table" or t.type == "admin" then return end
    local a = App()
    if a and a.send then pcall(a.send, t) return end
    if bindNet() then pcall(Net.Action.FireServer, Net.Action, t) end
end
local function request(t)
    if type(t) ~= "table" or t.type == "admin" then return nil end
    local a = App()
    if a and a.request then
        local ok, r = pcall(a.request, t)
        return ok and r or nil
    end
    if bindNet() and Net.Request then
        local ok, r = pcall(Net.Request.InvokeServer, Net.Request, t)
        return ok and r or nil
    end
    return nil
end

                                                                                                                       
local OWN = 0
local hookedBot, hookedOrig, hookWrapper
local function hookSearch()
    local B = M.Bot
    if not B or hookedBot == B then return end
    local orig = rawget(B, "onSearch")
    if type(orig) ~= "function" then return end
    local wrapper = function(...)
        if OWN > 0 then return end
        return orig(...)
    end
    hookedBot, hookedOrig, hookWrapper = B, orig, wrapper
    B.onSearch = wrapper
end
hookSearch()
                                                                       
onUnload(function()
    if hookedBot and hookWrapper and rawget(hookedBot, "onSearch") == hookWrapper then
        hookedBot.onSearch = hookedOrig
    end
end)

                                                                               
local function idx(alg)
    if type(alg) ~= "string" or #alg ~= 2 then return nil end
    local f, r = string.byte(alg, 1) - 96, string.byte(alg, 2) - 48
    if f < 1 or f > 8 or r < 1 or r > 8 then return nil end
    return (r - 1) * 8 + f
end
local function analyse(fen, moves, t, depth)
    local B = M.Bot
    if not B or not B.analyse then return nil end
    OWN = OWN + 1
    local ok, r = pcall(B.analyse, fen, moves, t, depth)
    OWN = OWN - 1
    return ok and type(r) == "table" and r or nil
end
                                                                         
                                                                                            
local function think(fen, moves, budget, depth, stale, rootLegal)
    local best, bestDepth = nil, -1
    budget = math.clamp(tonumber(budget) or 0.5, 0.05, 10)
    depth = math.clamp(math.floor(tonumber(depth) or 1), 1, 30)

    local started = os.clock()
    local chunk = legit() and math.min(budget, 0.28) or budget
    local attempts = 0
    while os.clock() - started < budget do
        if stale and stale() then return nil end
        local remaining = budget - (os.clock() - started)
        if remaining <= 0 then break end

        attempts = attempts + 1
        local slice = math.max(0.03, math.min(chunk, remaining))
        local result = analyse(fen, moves, slice, depth)
        if result then
            if result.terminal then
                result.source = result.source or "Libra Local"
                return result
            end
            local validBest = type(result.best) == "string" and #result.best >= 4
            if validBest and rootLegal then
                validBest = rootLegal[result.best] == true
            end
            if validBest then
                local resultDepth = tonumber(result.depth) or 0
                if not best or resultDepth >= bestDepth then
                    best, bestDepth = result, resultDepth
                end
                if result.mate or bestDepth >= depth then break end
            end
        end

        if os.clock() - started >= budget then break end
        task.wait()
        if stale and stale() then return nil end
                                                                            
        chunk = math.min(math.max(chunk, 0.12) * 1.2, math.max(0.12, budget * 0.5))
        if attempts >= 40 then break end
    end

    if not best and rootLegal and not (stale and stale()) then
                                                                                 
        local recoveryDepth = math.max(1, depth - 2)
        local recovery = analyse(fen, moves, math.min(0.30, budget), recoveryDepth)
        if recovery and type(recovery.best) == "string" and rootLegal[recovery.best] then
            best = recovery
        end
    end

    if best then best.source = best.source or "Libra Local" end
    return best
end
local function cpOf(r)
    if not r then return 0 end
    if r.mate then return r.mate > 0 and 2000 or -2000 end
    return math.clamp(tonumber(r.score) or 0, -2000, 2000)
end

local legalUcis
local lastStockfishWarning = 0
local function stockfishFallback(reason)
    if os.clock() - lastStockfishWarning > 15 then
        lastStockfishWarning = os.clock()
        notify("Stockfish", tostring(reason or "No valid API result") .. ". Using Libra Local.", "Warning")
    end
end

local function stockfishAnalyse(s, fen, depth, stale)
    if type(StockfishHttpRequest) ~= "function" then
        stockfishFallback("HTTP request is unavailable")
        return nil
    end
    if type(fen) ~= "string" or fen == "" then return nil end
    if stale and stale() then return nil end

    local url = "https://stockfish.online/api/s/v2.php?fen="
        .. HttpService:UrlEncode(fen)
        .. "&depth=" .. tostring(math.clamp(math.floor(tonumber(depth) or 10), 1, 30))

    local okRequest, response = pcall(StockfishHttpRequest, {
        Url = url,
        Method = "GET",
        Headers = { ["Accept"] = "application/json" },
        Timeout = 8,
    })
    if not okRequest or type(response) ~= "table" then
        stockfishFallback("API request failed")
        return nil
    end
    local statusCode = tonumber(response.StatusCode or response.Status or 200)
    if statusCode and (statusCode < 200 or statusCode >= 300) then
        stockfishFallback("API returned HTTP " .. tostring(statusCode))
        return nil
    end

    local body = response.Body or response.body
    if type(body) ~= "string" or body == "" then
        stockfishFallback("API returned an empty response")
        return nil
    end
    if stale and stale() then return nil end

    local okJson, data = pcall(function() return HttpService:JSONDecode(body) end)
    if not okJson or type(data) ~= "table" then
        stockfishFallback("API returned invalid JSON")
        return nil
    end
    local best = type(data.bestmove) == "string" and data.bestmove:match("^bestmove%s+(%w+)") or nil
    if not best then
        stockfishFallback("API response had no best move")
        return nil
    end

                                                                                  
    local legal = legalUcis(s)
    if not table.find(legal, best) then
        stockfishFallback("API move was not legal in the current position")
        return nil
    end

    local eval = tonumber(data.evaluation)
    local sideToMove = fen:match("%s([wb])%s") or "w"
    local score = eval and math.floor(eval * 100) or 0
    if sideToMove == "b" then score = -score end

    local mate = tonumber(data.mate)
    if mate and sideToMove == "b" then mate = -mate end
    return {
        best = best,
        score = score,
        depth = tonumber(data.depth) or depth,
        mate = mate,
        terminal = data.terminal,
        source = "Stockfish API",
    }
end

local function evalText(r)
    if not r then return "?" end
    if r.terminal == "checkmate" then return "#" end
    if r.mate then return (r.mate > 0 and "+M" or "-M") .. math.abs(r.mate) end
    return string.format("%+.1f", cpOf(r) / 100)
end
local function winPct(cp) return 50 + 50 * (2 / (1 + math.exp(-0.00368208 * cp)) - 1) end

local function sideToMoveFromFen(fen)
    if type(fen) ~= "string" then return "w" end
    return fen:match("%s([wb])%s") or "w"
end

                                                                                                  
local function whiteScoreCp(result, fen)
    local cp = cpOf(result)
    return sideToMoveFromFen(fen) == "b" and -cp or cp
end

local function whiteMateIn(result, fen)
    local mate = result and tonumber(result.mate)
    if not mate then return nil end
    return sideToMoveFromFen(fen) == "b" and -mate or mate
end

local function whiteEvalText(result, fen)
    if not result then return "Unavailable" end
    if result.terminal == "checkmate" then return "Checkmate" end
    local mate = whiteMateIn(result, fen)
    if mate then
        return (mate > 0 and "White mates in " or "Black mates in ") .. tostring(math.abs(mate))
    end
    return string.format("%+.2f", whiteScoreCp(result, fen) / 100)
end
local function argsFor(s, ply)
    local fen, moves
    local ok, a, b = pcall(function() return s:searchArgs() end)
    if ok then fen, moves = a, b or {} else fen, moves = s.startFen, table.clone(s.ucis or {}) end
    if s.summonPly then return fen, moves end
    if ply and ply < #moves then
        local t = {}
        for i = 1, ply do t[i] = moves[i] end
        moves = t
    end
    return fen, moves
end
local function supported(s)
    if type(s) ~= "table" or type(s.ucis) ~= "table" or not s.engine then return false end
    if s.fog or (s.vdef and s.vdef.duck) then return false end
    if s.variant ~= nil and s.variant ~= "chess960" then return false end
    return s.kind == "online" or s.kind == "bot" or s.kind == "puzzle" or s.kind == "rush"
        or s.kind == "watch" or s.kind == "analysis" or s.kind == "review"
end
legalUcis = function(s)
    local out = {}
    pcall(function()
        for _, m in ipairs(s.engine:legalMoves()) do
            local u = s.engine:moveToUci(m)
            if type(u) == "string" then table.insert(out, u) end
        end
    end)
    return out
end
local function myTurn(s)
    local ok, v = pcall(function() return s:isMyTurn() end)
    return ok and v
end

                                                                                                          
local function tapInput(n)
    if not VIM then return end
    for _ = 1, n do
        pcall(function()
            VIM:SendKeyEvent(true, Enum.KeyCode.F13, false, game)
            task.wait()
            VIM:SendKeyEvent(false, Enum.KeyCode.F13, false, game)
        end)
        task.wait(legit() and jitter(0.04, 0.12) or 0)
    end
end
local function playUci(s, uci)
    local a = App()
    if not a or a.session ~= s or s.over or type(uci) ~= "string" then return false end
    local from, to = idx(uci:sub(1, 2)), idx(uci:sub(3, 4))
    local promo = PROMO[uci:sub(5, 5)] or 0
    if not (from and to) then return false end
    local okF, mv = pcall(function() return s:findMove(from, to, promo) end)
    if not okF or not mv then return false end
    if s.viewPly ~= #s.ucis then
        s.viewPly = #s.ucis
        pcall(a.render, { animate = false })
    end
    tapInput(legit() and math.random(1, 3) or 1)
    if a.session ~= s or s.over then return false end
    local board = a.board
    local committed = false
    if board then
        committed = pcall(function() board:commit(from, to, promo, false) end)
    end
    if not committed and type(a.onBoardMove) == "function" then
        committed = pcall(a.onBoardMove, from, to, promo, false)
    end
    return committed
end

                                                                        
                                                                                              
local ARROW_BEST, ARROW_THREAT = "uSAR_best", "uSAR_threat"
local drawn = {}
local arrowState = {}
local function setArrow(name, from, to, color)
    if from and to then
        arrowState[name] = { from = from, to = to, color = color }
    else
        arrowState[name] = nil
    end
    local a = App()
    local b = a and a.board
    if not b or type(b.setArrow) ~= "function" then return end
    if from and to then
        local ok = pcall(function() b:setArrow(name, from, to, color, 0.22) end)
        if ok then drawn[name] = true end
    elseif drawn[name] then
        pcall(function() b:setArrow(name, nil) end)
        drawn[name] = nil
    end
end
local function arrowFor(name, uci, color)
    if type(uci) ~= "string" then setArrow(name, nil) return end
    setArrow(name, idx(uci:sub(1, 2)), idx(uci:sub(3, 4)), color)
end
local function restoreArrows()
    if UNLOADED then return end
    local a = App()
    local b = a and a.board
    if not b or type(b.setArrow) ~= "function" then return end
    for name, state in pairs(arrowState) do
        if state and state.from and state.to then
            local ok = pcall(function()
                b:setArrow(name, state.from, state.to, state.color, 0.22)
            end)
            if ok then drawn[name] = true end
        end
    end
end

local evalGui, evalBar, evalFill, evalLabel
local function ensureEval()
    if evalGui then return end
    evalGui = Instance.new("ScreenGui")
    evalGui.Name = "LibraRoChess_Eval"
    evalGui.ResetOnSpawn = false
    evalGui.IgnoreGuiInset = true
    evalGui.DisplayOrder = 50
    evalGui.Parent = guiParent
    evalBar = Instance.new("Frame")
    evalBar.BackgroundColor3 = Color3.fromRGB(40, 40, 44)
    evalBar.BorderSizePixel = 0
    evalBar.Size = UDim2.fromOffset(14, 300)
    evalBar.Position = UDim2.new(0, 12, 0.5, -150)
    evalBar.ClipsDescendants = true
    evalBar.Parent = evalGui
    Instance.new("UICorner", evalBar).CornerRadius = UDim.new(0, 4)
    evalFill = Instance.new("Frame")
    evalFill.BackgroundColor3 = Color3.fromRGB(235, 235, 235)
    evalFill.BorderSizePixel = 0
    evalFill.Size = UDim2.fromScale(1, 0.5)
    evalFill.AnchorPoint = Vector2.new(0, 1)
    evalFill.Position = UDim2.fromScale(0, 1)
    evalFill.Parent = evalBar
    evalLabel = Instance.new("TextLabel")
    evalLabel.BackgroundTransparency = 1
    evalLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
    evalLabel.TextStrokeTransparency = 0.4
    evalLabel.Font = Enum.Font.GothamBold
    evalLabel.TextSize = 12
    evalLabel.Size = UDim2.fromOffset(60, 16)
    evalLabel.Text = "0.0"
    evalLabel.Parent = evalGui
end
local function hideEval()
    if evalGui then evalGui:Destroy() evalGui, evalBar, evalFill, evalLabel = nil, nil, nil, nil end
end
local lastEval
local lastEvalFen
local function showEval(r, fen)
    if not S.EvalBar then hideEval() return end
    ensureEval()
    lastEval = r or lastEval
    lastEvalFen = fen or lastEvalFen
    local a = App()
    local b = a and a.board
    local flipped = b and b.flipped
    local frame = b and b.frame
    if frame and frame.AbsoluteSize.Y > 20 then
        local inset = Vector2.zero
        local sg = frame:FindFirstAncestorOfClass("ScreenGui")
        if sg and not sg.IgnoreGuiInset then inset = GuiService:GetGuiInset() end
        local p, sz = frame.AbsolutePosition + inset, frame.AbsoluteSize
        evalBar.Position = UDim2.fromOffset(p.X - 20, p.Y)
        evalBar.Size = UDim2.fromOffset(14, sz.Y)
        evalLabel.Position = UDim2.fromOffset(p.X - 43, p.Y + sz.Y + 2)
    else
        evalBar.Position = UDim2.new(0, 12, 0.5, -150)
        evalBar.Size = UDim2.fromOffset(14, 300)
        evalLabel.Position = UDim2.new(0, -10, 0.5, 152)
    end
    local w = winPct(whiteScoreCp(lastEval, lastEvalFen)) / 100
    evalFill.AnchorPoint = flipped and Vector2.new(0, 0) or Vector2.new(0, 1)
    evalFill.Position = flipped and UDim2.fromScale(0, 0) or UDim2.fromScale(0, 1)
    evalFill.Size = UDim2.fromScale(1, math.clamp(w, 0.02, 0.98))
    evalLabel.Text = whiteEvalText(lastEval, lastEvalFen)
end
local function clearVisuals()
    setArrow(ARROW_BEST, nil)
    setArrow(ARROW_THREAT, nil)
end
onUnload(function()
    clearVisuals()
    hideEval()
end)

                                                                                                                  
local hookedBoard, promoWrapper, promoOwn
local function hookPromo()
    local a = App()
    local b = a and a.board
    if not b or hookedBoard == b then return end
    hookedBoard = b
    local orig = b.showPromotion
    if type(orig) ~= "function" then return end
    promoOwn = rawget(b, "showPromotion")
    promoWrapper = function(self, from, to, color, cb, restore, choices, ...)
        if S.AutoQueen and not UNLOADED and type(cb) == "function" and from ~= to
            and (choices == nil or (type(choices) == "table" and table.find(choices, 5))) then
            task.defer(cb, 5)
            return
        end
        return orig(self, from, to, color, cb, restore, choices, ...)
    end
    b.showPromotion = promoWrapper
end
                                                                                                        
onUnload(function()
    if hookedBoard and promoWrapper and rawget(hookedBoard, "showPromotion") == promoWrapper then
        rawset(hookedBoard, "showPromotion", promoOwn)
    end
end)

                                                                                             
                                                                      
                                                                                           
local ELO_PROFILES = {
    [1] =    { depth = 1,  maxLoss = 1800, timeScale = 0.35 },
    [500] =  { depth = 2,  maxLoss = 1200, timeScale = 0.45 },
    [700] =  { depth = 3,  maxLoss = 800,  timeScale = 0.55 },
    [1240] = { depth = 5,  maxLoss = 420,  timeScale = 0.70 },
    [1350] = { depth = 7,  maxLoss = 300,  timeScale = 0.82 },
    [1600] = { depth = 10, maxLoss = 180,  timeScale = 1.00 },
    [2800] = { depth = 30, maxLoss = 45,   timeScale = 1.45 },
}
local function strengthProfile()
    return ELO_PROFILES[tonumber(S.StrengthElo) or 1600] or ELO_PROFILES[1600]
end

local function allocateSearchTime(s, configured, profile, isMine)
    local budget = math.clamp((tonumber(configured) or 1) * (profile.timeScale or 1), 0.05, 10)
    if s and s.kind == "online" and isMine and s.clocks and s.myColor then
        local okClock, milliseconds = pcall(function()
            return s:clockFor(s.myColor, workspace:GetServerTimeNow())
        end)
        local remain = okClock and tonumber(milliseconds) and milliseconds / 1000 or nil
        if remain and remain > 0 then
            local increment = s.tc and tonumber(s.tc.inc) or 0
            local movesLeft = math.max(14, 40 - (#s.ucis / 2))
            local softAllocation = remain / movesLeft + increment * 0.65
            local clockCeiling = math.max(0.05, remain * 0.18)
            budget = math.min(budget, math.max(0.05, math.min(softAllocation * 0.75, clockCeiling)))
        end
    end
    return math.clamp(budget, 0.05, 10)
end

local function bookPick(s, moves)
    if S.EngineBot ~= "Libra" then return nil end
    if not S.Book or not M.Bot or not M.Bot.bookMove then return nil end
    if s.kind ~= "online" and s.kind ~= "bot" then return nil end
    if s.variant ~= nil or (s.startFen and s.startFen ~= START_FEN) or #moves > 24 then return nil end
    local ok, u = pcall(M.Bot.bookMove, moves, { rating = 2200 }, { force = not legit() })
    return ok and type(u) == "string" and u or nil
end
local function chooseMove(s, fen, moves, res)
    if not res or not res.best then return nil end
    local best = res.best
    if res.mate then return best end

    local humanize = math.clamp(tonumber(S.Humanize) or 0, 0, 100)
    if humanize <= 0 or math.random(1, 100) > humanize then return best end

    local legal = legalUcis(s)
    if #legal < 2 then return best end
    local me = s.myColor or 1
    local profile = strengthProfile()
    local maxLoss = profile.maxLoss

    local function after(u)
        local nm = table.clone(moves)
        table.insert(nm, u)
        local r = analyse(fen, nm, 0.04, 3)
        if not r or r.mate then return nil end
        return cpOf(r) * me
    end

    local bestS = after(best)
    if not bestS then return best end
    local pool = {}
    for i, u in ipairs(legal) do
        if u ~= best then
            local sc = after(u)
            if sc and bestS - sc <= maxLoss and not (bestS > 150 and sc < 60) then
                table.insert(pool, u)
            end
        end
        if i % 5 == 0 then task.wait() end
    end
    if #pool == 0 then return best end
    return pool[math.random(1, #pool)]
end
local function humanDelay(s, uci, legalCount)
    if not legit() or not S.HumanDelay then return S.Delay end
    local remain
    if s.kind == "online" and s.clocks and s.myColor then
        local ok, ms = pcall(function() return s:clockFor(s.myColor, workspace:GetServerTimeNow()) end)
        if ok and tonumber(ms) then remain = ms / 1000 end
    end
    if not remain then
        return jitter(S.MinThink, math.max(S.MinThink, S.MaxThink * 0.3))
    end
    if S.Panic and remain <= S.PanicSec then return jitter(0.12, 0.35) end
    local inc = s.tc and tonumber(s.tc.inc) or 0
    local ply = #s.ucis
    local movesLeft = math.max(16, 42 - ply / 2)
    local t = (remain / movesLeft + inc * 0.75) * jitter(0.35, 1.55)
    if ply < 14 then t = t * 0.45 end
    local last = s.ucis[#s.ucis]
    local quick = legalCount == 1 or (type(last) == "string" and type(uci) == "string" and last:sub(3, 4) == uci:sub(3, 4))
    if quick then t = t * 0.35 end
    local cap = math.max(S.MinThink, math.min(S.MaxThink, remain * 0.2))
    return math.clamp(tonumber(t) or S.MinThink, S.MinThink, cap)
end

                                                                            
local moving = false
local missedRun = {}
local stats = {
    w = 0, l = 0, d = 0, puzzles = 0,
    eval = nil, whiteCp = nil, mateWhite = nil, best = nil, depth = 0,
    source = nil, searching = false, status = "Waiting for a position",
}
local function puzzleSol(s)
    local pz = s.pz
    if type(pz) ~= "table" or pz.live or type(pz.sol) ~= "table" then return nil end
    local u = pz.sol[pz.step]
    return type(u) == "string" and u or nil
end
local A = {
    key = nil,
    res = nil,
    session = nil,
    fen = nil,
    threat = nil,
    fails = {},
    retryAt = {},
    retrySearchAt = 0,
    searchingKey = nil,
    scheduledKey = nil,
    lastPlayedKey = nil,
}
local lastRuntimeWarning = {}
local function reportRuntimeError(where, err)
    local now = os.clock()
    if now - (lastRuntimeWarning[where] or 0) < 5 then return end
    lastRuntimeWarning[where] = now
    local message = tostring(err)
    warn("[Libra] " .. tostring(where) .. ": " .. message)
    stats.status = tostring(where) .. " error: " .. message
end
local function moveEnabled(s)
    if not s then return false end
    if s.kind == "online" then return S.AutoMove end
    if s.kind == "bot" then return S.AutoMove or S.BotFarm end
    if s.kind == "puzzle" then return S.AutoSolve end
    if s.kind == "rush" then return S.AutoSolve or S.AutoSprint end
    return false
end
local function playTurn(s, uci, res, fen, moves, key)
    local outcome = "stale"
    local okRun, runError = pcall(function()
        local a = App()
        local startPly = #s.ucis
        local function stale()
            return UNLOADED or not a or a.session ~= s or s.over
                or #s.ucis ~= startPly or not myTurn(s)
                or not moveEnabled(s) or A.key ~= key
        end
        local puzzle = s.kind == "puzzle" or s.kind == "rush"
        local delay
        if puzzle then
            local pz = s.pz
            local started = os.clock()
            while pz and pz.busy and os.clock() - started < 4 do
                if stale() then outcome = "stale" return end
                task.wait(0.05)
            end
            if not pz or pz.done or pz.wrong or pz.busy then
                outcome = "idle"
                return
            end
            uci = puzzleSol(s) or uci or (res and res.best)
            local run = pz.run
            local token = run and run.token
            if legit() and s.kind == "rush" and token and not missedRun[token]
                and pz.step == 1 and math.random() < 0.03 then
                local legal = legalUcis(s)
                local wrong = {}
                for _, candidate in ipairs(legal) do
                    if candidate ~= uci then table.insert(wrong, candidate) end
                end
                if #wrong > 0 then
                    missedRun[token] = true
                    uci = wrong[math.random(1, #wrong)]
                end
            end
            delay = S.PuzzleDelay > 0 and S.PuzzleDelay * jitter(0.6, 1.4) or S.Delay
        else
            uci = uci or chooseMove(s, fen, moves, res)
            delay = humanDelay(s, uci, #legalUcis(s))
        end
        if not uci then
            outcome = "idle"
            return
        end
        local elapsed = 0
        if s.kind == "online" and tonumber(s.turnStart) then
            elapsed = math.max(0, workspace:GetServerTimeNow() - s.turnStart)
        end
        local waitFor = math.max(0, delay - elapsed)
        local started = os.clock()
        while os.clock() - started < waitFor do
            if stale() then outcome = "stale" return end
            task.wait(0.05)
        end
        if stale() then outcome = "stale" return end
        if not playUci(s, uci) then
            outcome = "failed"
            return
        end
        local confirmUntil = os.clock() + 1.2
        while os.clock() < confirmUntil and a.session == s and not s.over and #s.ucis == startPly do
            task.wait(0.05)
        end
        if #s.ucis > startPly or s.over or a.session ~= s then
            outcome = "played"
        else
            outcome = "failed"
        end
    end)
    if not okRun then
        outcome = "failed"
        reportRuntimeError("Move execution", runError)
    end
    return outcome
end
local function schedulePlayTurn(s, uci, res, fen, moves)
    local key = A.key
    if not key or moving or A.scheduledKey == key or A.lastPlayedKey == key then return end
    if A.session ~= s or not moveEnabled(s) or not myTurn(s) then return end
    if os.clock() < (A.retryAt[key] or 0) then return end
    local failures = A.fails[key] or 0
    if failures >= 5 then
        stats.status = "Move failed repeatedly; tap the board to retry"
        return
    end
    moving = true
    A.scheduledKey = key
    task.spawn(function()
        local outcome = playTurn(s, uci, res, fen, moves, key)
        moving = false
        if A.scheduledKey == key then A.scheduledKey = nil end
        if UNLOADED or A.key ~= key then return end
        if outcome == "played" then
            A.fails[key] = nil
            A.retryAt[key] = nil
            A.lastPlayedKey = key
            stats.status = "Move accepted; syncing board"
        elseif outcome == "failed" then
            local count = (A.fails[key] or 0) + 1
            A.fails[key] = count
            if count < 5 then
                A.retryAt[key] = os.clock() + math.min(0.25 * (2 ^ (count - 1)), 2)
                stats.status = "Move attempt failed; retrying"
            else
                stats.status = "Move failed repeatedly; tap the board to retry"
                reportRuntimeError("Move execution", "Board rejected the move after 5 attempts")
            end
        else
            A.retryAt[key] = os.clock() + (outcome == "idle" and 0.45 or 0.20)
        end
    end)
end
local function refreshCachedVisuals(s, viewOK, ply, live, puzzle)
    if not viewOK or A.session ~= s then
        clearVisuals()
        return
    end
    local result = A.res
    if S.BestArrow and result and result.best then
        arrowFor(ARROW_BEST, result.best, Color3.fromRGB(90, 200, 120))
    else
        setArrow(ARROW_BEST, nil)
    end
    if S.ThreatArrow and ply == live and not puzzle and A.threat then
        arrowFor(ARROW_THREAT, A.threat, Color3.fromRGB(230, 80, 80))
    else
        setArrow(ARROW_THREAT, nil)
    end
    if S.EvalBar and result then
        showEval(result, A.fen)
    elseif not S.EvalBar then
        hideEval()
    end
end
local lastVisualRefresh = 0
local function engineTick()
    local a = App()
    if not a or not M.Bot then return end
    hookSearch()
    hookPromo()
    local s = a.session
    if not supported(s) or s.over then
        stats.searching = false
        stats.status = s and s.over and "Game ended" or "Waiting for a position"
        stats.eval, stats.whiteCp, stats.mateWhite = nil, nil, nil
        stats.best, stats.depth, stats.source = nil, 0, nil
        clearVisuals()
        A.key, A.res, A.session, A.fen, A.threat = nil, nil, nil, nil, nil
        A.searchingKey = nil
        return
    end
    local myGame = s.kind == "online" or s.kind == "bot"
    local puzzle = s.kind == "puzzle" or s.kind == "rush"
    local needMove = (myGame and (S.AutoMove or (s.kind == "bot" and S.BotFarm)))
        or (puzzle and (S.AutoSolve or (s.kind == "rush" and S.AutoSprint)))
    local viewOK = (myGame or S.Everywhere)
        and (S.EvalIndicator or S.BestArrow or S.ThreatArrow or S.EvalBar or S.StatsHUD)
    if not needMove and not viewOK then
        clearVisuals()
        A.key, A.res, A.session, A.fen, A.threat = nil, nil, nil, nil, nil
        A.searchingKey = nil
        return
    end
    local live = #s.ucis
    local ply = needMove and live or math.min(tonumber(s.viewPly) or live, live)
    local mine = ply == live and myTurn(s)
    local fen, moves = argsFor(s, ply)
    if type(fen) ~= "string" or type(moves) ~= "table" then
        stats.searching = false
        stats.status = "Position data unavailable"
        A.key, A.res, A.searchingKey = nil, nil, nil
        return
    end
    local moveSignature = table.concat(moves, ",")
    local viewPlyAtStart = tonumber(s.viewPly) or live
    local key = table.concat({
        tostring(s), tostring(live), tostring(ply), tostring(fen), moveSignature,
        tostring(mine), tostring(needMove), tostring(S.EngineBot), tostring(S.StrengthElo),
        tostring(S.Humanize), tostring(S.Depth), tostring(S.Think), tostring(S.Book),
        tostring(S.Mode), tostring(S.Delay), tostring(S.HumanDelay), tostring(S.MinThink),
        tostring(S.MaxThink), tostring(S.Panic), tostring(S.PanicSec), tostring(S.PuzzleDelay),
        tostring(S.PuzzleThink), tostring(puzzle and s.pz and s.pz.step or "-"),
        tostring(S.EvalIndicator), tostring(S.BestArrow), tostring(S.ThreatArrow),
        tostring(S.EvalBar), tostring(S.Everywhere), tostring(S.StatsHUD),
    }, "\31")
    if key ~= A.key then
        A.key = key
        A.res, A.session, A.fen, A.threat = nil, s, fen, nil
        A.searchingKey = nil
        A.lastPlayedKey = nil
        A.retrySearchAt = 0
    else
        if os.clock() - lastVisualRefresh >= 0.20 then
            refreshCachedVisuals(s, viewOK, ply, live, puzzle)
            restoreArrows()
            lastVisualRefresh = os.clock()
        end
        if A.res then
            if needMove and mine and A.res.best then
                schedulePlayTurn(s, nil, A.res, fen, moves)
            end
            return
        end
        if A.searchingKey == key or os.clock() < (A.retrySearchAt or 0) then return end
    end
    if A.searchingKey == key then return end
    A.searchingKey = key
    if needMove and mine then
        local quick = puzzle and puzzleSol(s) or (not puzzle and bookPick(s, moves))
        if quick then
            A.res = { best = quick, score = 0, depth = 0, source = puzzle and "Puzzle Solution" or "Libra Opening Book" }
            A.searchingKey = nil
            stats.searching = false
            stats.status = puzzle and "Puzzle solution selected" or "Opening book move selected"
            stats.eval, stats.whiteCp, stats.mateWhite = "Not evaluated", nil, nil
            stats.best, stats.depth, stats.source = quick, 0, A.res.source
            refreshCachedVisuals(s, viewOK, ply, live, puzzle)
            restoreArrows()
            lastVisualRefresh = os.clock()
            schedulePlayTurn(s, quick, A.res, fen, moves)
            return
        end
    end
    local profile = strengthProfile()
    local configuredBudget = puzzle and S.PuzzleThink or S.Think
    local budget = allocateSearchTime(s, configuredBudget, profile, mine)
    if not mine then budget = math.min(budget, 0.6) end
    local requestedDepth = puzzle and (S.Depth + 4) or S.Depth
    local depth = math.max(1, math.min(30, requestedDepth, profile.depth))
    local liveLegal = nil
    if ply == live then
        liveLegal = legalUcis(s)
        local inCheck = false
        pcall(function() inCheck = s.engine:inCheck() end)
        if inCheck then depth = math.min(30, depth + 2) end
        if #liveLegal > 0 and #liveLegal <= 3 then depth = math.min(30, depth + 1) end
    end
    if liveLegal and #liveLegal <= 3 then budget = math.min(10, budget * 1.20) end
    stats.searching = true
    stats.status = "Analyzing position"
    stats.eval = nil
    stats.whiteCp = nil
    stats.mateWhite = nil
    stats.best = nil
    stats.depth = 0
    stats.source = S.EngineBot == "Stockfish" and "Stockfish API → Libra Local fallback" or "Libra Local"
    local rootLegal = nil
    if liveLegal then
        rootLegal = {}
        for _, move in ipairs(liveLegal) do rootLegal[move] = true end
    end
    local function stale()
        return UNLOADED or A.key ~= key or a.session ~= s or #s.ucis ~= live
            or s.over or (not needMove and (tonumber(s.viewPly) or live) ~= viewPlyAtStart)
    end
    local res
    if S.EngineBot == "Stockfish" and ply == live and s.engine and type(s.engine.getFen) == "function" then
        local okFen, liveFen = pcall(function() return s.engine:getFen() end)
        if okFen and type(liveFen) == "string" then
            res = stockfishAnalyse(s, liveFen, depth, stale)
        end
    end
    if not res then
        res = think(fen, moves, budget, depth, stale, rootLegal)
    end
    if stale() then
        if A.searchingKey == key then A.searchingKey = nil end
        if A.key == key then stats.searching = false end
        return
    end
    A.res, A.session, A.fen = res, s, fen
    if A.searchingKey == key then A.searchingKey = nil end
    stats.searching = false
    stats.status = res and "Evaluation ready" or "No valid engine result"
    stats.eval = res and whiteEvalText(res, fen) or "Unavailable"
    stats.whiteCp = res and whiteScoreCp(res, fen) or nil
    stats.mateWhite = res and whiteMateIn(res, fen) or nil
    stats.best = res and res.best or "-"
    stats.depth = res and tonumber(res.depth) or 0
    stats.source = res and (res.source or (S.EngineBot == "Stockfish" and "Stockfish API" or "Libra Local")) or "No result"
    if viewOK and S.ThreatArrow and ply == live and not puzzle then
        local okT, threat = pcall(function()
            local e = s.engine
            if e:inCheck() then return nil end
            local parts = string.split(e:getFen(), " ")
            parts[2] = parts[2] == "w" and "b" or "w"
            parts[4] = "-"
            local r = analyse(table.concat(parts, " "), {}, 0.12, 5)
            return r and r.best
        end)
        A.threat = okT and threat or nil
    end
    refreshCachedVisuals(s, viewOK, ply, live, puzzle)
    restoreArrows()
    lastVisualRefresh = os.clock()
    if needMove and mine and res and res.best then
        schedulePlayTurn(s, nil, res, fen, moves)
    elseif needMove and mine and not res then
        A.retrySearchAt = os.clock() + 0.55
    end
end
local function protectedEngineTick()
    local okTick, tickError = pcall(engineTick)
    if not okTick then
        stats.searching = false
        if A.searchingKey == A.key then A.searchingKey = nil end
        A.retrySearchAt = os.clock() + 0.5
        reportRuntimeError("Engine loop", tickError)
    end
end
task.spawn(function()
    while not UNLOADED do
        task.wait(0.05)
        protectedEngineTick()
    end
end)
task.spawn(function()
    while not UNLOADED do
        task.wait(0.3)
        if S.EvalBar and lastEval then pcall(showEval, nil) elseif not S.EvalBar then hideEval() end
    end
end)

local function onBoardInputEnded(input)
    local inputType = input and input.UserInputType
    if inputType ~= Enum.UserInputType.Touch and inputType ~= Enum.UserInputType.MouseButton1 then return end
    task.delay(0.04, restoreArrows)
    task.delay(0.16, restoreArrows)
    task.delay(0.34, restoreArrows)
end
local boardInputConnection = UserInputService.InputEnded:Connect(onBoardInputEnded)
onUnload(function()
    if boardInputConnection then
        boardInputConnection:Disconnect()
        boardInputConnection = nil
    end
end)

                                                                                                                         
local function visibleChain(g)
    local p = g
    while p and p:IsA("GuiObject") do
        if not p.Visible then return false end
        if p:IsA("CanvasGroup") and p.GroupTransparency > 0.95 then return false end
        p = p.Parent
    end
    if p and p:IsA("LayerCollector") and not p.Enabled then return false end
    return true
end
local function activate(btn)
    if firesignal then
        if pcall(firesignal, btn.Activated) then return true end
    end
    if getconnections then
        local okC, list = pcall(getconnections, btn.Activated)
        if okC and type(list) == "table" and #list > 0 then
            for _, c in ipairs(list) do
                pcall(function() if c.Fire then c:Fire() elseif c.Function then c.Function() end end)
            end
            return true
        end
    end
    if VIM then
        local inset = Vector2.zero
        local sg = btn:FindFirstAncestorOfClass("ScreenGui")
        if sg and not sg.IgnoreGuiInset then inset = GuiService:GetGuiInset() end
        local p = btn.AbsolutePosition + btn.AbsoluteSize / 2 + inset
        pcall(function()
            VIM:SendMouseButtonEvent(p.X, p.Y, 0, true, game, 0)
            task.wait(0.05)
            VIM:SendMouseButtonEvent(p.X, p.Y, 0, false, game, 0)
        end)
        return true
    end
    return false
end
local function clickText(texts)
    local a = App()
    local root = (a and a.gui) or LocalPlayer:FindFirstChild("PlayerGui")
    if not root then return false end
    for _, d in ipairs(root:GetDescendants()) do
        if (d:IsA("TextLabel") or d:IsA("TextButton")) and table.find(texts, d.Text) and visibleChain(d) then
            local btn = d:IsA("GuiButton") and d or d:FindFirstAncestorWhichIsA("GuiButton")
            if btn and btn.AbsoluteSize.X > 0 and visibleChain(btn) then return activate(btn) end
        end
    end
    return false
end

                                                                                                                      
local function onEvent(p)
    if UNLOADED or type(p) ~= "table" then return end
    local a = App()
    local s = a and a.session
    if p.type == "challenge" and S.AutoChallenge and p.id then
        task.wait(legit() and jitter(1, 2.5) or S.Delay)
        send({ type = "challengeResponse", accept = true, id = p.id })
        if a and a.modals and a.modals.challengeGone then pcall(a.modals.challengeGone, p.id) end
    elseif p.type == "drawOffer" and S.SmartDraw and s and s.id == p.id and A.session == s and A.res then
        local cp = cpOf(A.res) * (s.myColor or 1)
        local accept = cp <= -S.DrawAt * 100
        if accept or cp >= 100 then
            task.wait(legit() and jitter(1, 3) or S.Delay)
            if a.respondDraw then pcall(a.respondDraw, accept) else send({ type = "drawResponse", id = s.id, accept = accept }) end
        end
    elseif p.type == "rematchOffer" and S.AutoRematch and s and s.id == p.id then
        task.wait(legit() and jitter(1, 2.5) or S.Delay)
        if a.rematch then pcall(a.rematch) else send({ type = "rematch", id = p.id }) end
    elseif p.type == "gameEnd" and s and s.id == p.id and s.myColor then
        local r = p.result
        if r == "1/2-1/2" then stats.d = stats.d + 1
        elseif r == "1-0" or r == "0-1" then
            if (r == "1-0") == (s.myColor == 1) then stats.w = stats.w + 1 else stats.l = stats.l + 1 end
        end
    end
end
if Net.Event then Net.Event.OnClientEvent:Connect(function(p) task.spawn(pcall, onEvent, p) end) end

                                                                                                                  
local lastGame
local flow = { overKey = nil, overAt = 0, rematched = false, queueAt = 0, botAt = 0, nextAt = 0, sprintAt = 0,
    puzzleId = nil, puzzleSeen = 0, counted = {}, botOver = nil }
local function inLive(a)
    local ok, v = pcall(a.inLiveGame)
    return ok and v
end
local function queue(a)
    if os.clock() - flow.queueAt < 5 then return end
    flow.queueAt = os.clock()
    if a and a.startSearch then pcall(a.startSearch, S.TC) else send({ type = "queue", tc = S.TC }) end
end
local function flowTick()
    local a = App()
    if not a then
        if S.AutoQueue then queue(nil) end
        return
    end
    local s = a.session
                                                        
    if s and (s.kind == "online" or s.kind == "bot") and s.over and supported(s) and #s.ucis > 1 then
        if not lastGame or lastGame.ref ~= s then
            lastGame = { ref = s, startFen = s.startFen, ucis = table.clone(s.ucis), sans = table.clone(s.sans or {}), myColor = s.myColor }
            if s.kind == "bot" and s.result and s.myColor then
                if s.result == "1/2-1/2" then stats.d = stats.d + 1
                elseif (s.result == "1-0") == (s.myColor == 1) then stats.w = stats.w + 1 else stats.l = stats.l + 1 end
            end
        end
    end
                             
    if s and s.kind == "puzzle" and type(s.pz) == "table" and s.pz.done and type(s.pz.data) == "table" and s.pz.data.id then
        local id = s.pz.data.id
        if not flow.counted[id] and not s.pz.missed then flow.counted[id] = true stats.puzzles = stats.puzzles + 1 end
    end

                                 
    if s and s.kind == "online" and s.over then
        local k = tostring(s)
        if k ~= flow.overKey then flow.overKey, flow.overAt, flow.rematched = k, os.clock(), false end
        if S.AutoRematch and not flow.rematched then
            flow.rematched = true
            task.wait(legit() and jitter(1.5, 3) or S.Delay)
            pcall(a.rematch)
        end
        local gap = S.AutoRematch and 8 or (legit() and 4 or 0.5)
        if S.AutoQueue and os.clock() - flow.overAt > gap then queue(a) end
        return
    end
    if S.AutoQueue and not inLive(a) and not a.searching and not a.joining then queue(a) end

               
    if S.BotFarm and not a.searching and not a.joining then
        if s and s.kind == "bot" and s.over then
            if flow.botOver ~= s then flow.botOver, flow.botAt = s, os.clock() end
            if os.clock() - flow.botAt >= S.FarmWait then
                local color = S.BotColor == "White" and "white" or (S.BotColor == "Black" and "black" or "random")
                flow.botAt = os.clock() + 3
                pcall(a.startBotGame, S.BotId, color)
            end
        elseif not inLive(a) and os.clock() - flow.botAt > 3 then
            flow.botAt = os.clock()
            local color = S.BotColor == "White" and "white" or (S.BotColor == "Black" and "black" or "random")
            pcall(a.startBotGame, S.BotId, color)
        end
    end

                       
    if S.AutoNext and not inLive(a) and os.clock() >= flow.nextAt then
        if not s or s.kind ~= "puzzle" then
            flow.nextAt = os.clock() + 4
            pcall(a.openPuzzles)
        else
            local pz = s.pz
            local id = type(pz) == "table" and type(pz.data) == "table" and pz.data.id
            if id ~= flow.puzzleId then flow.puzzleId, flow.puzzleSeen = id, os.clock() end
            local finished = s.over or (type(pz) == "table" and pz.done)
            local stuck = os.clock() - flow.puzzleSeen > 40
            if finished or stuck then
                flow.nextAt = os.clock() + (legit() and jitter(1.2, 2.5) or 0.6)
                task.wait(legit() and jitter(0.6, 1.4) or S.Delay)
                if not clickText({ "Next", "Next Puzzle" }) then
                    pcall(a.goHome)
                    task.wait(0.3)
                    pcall(a.openPuzzles)
                end
                flow.puzzleSeen = os.clock()
            end
        end
    end

                    
    if S.AutoSprint and not inLive(a) and os.clock() - flow.sprintAt > 5 then
        local running = s and s.kind == "rush" and not s.over
        if not running then
            flow.sprintAt = os.clock()
            pcall(a.openRush)
            task.wait(legit() and jitter(0.8, 1.6) or 0.6)
            clickText({ "Start", "Play Again" })
        end
    end
end
task.spawn(function()
    while not UNLOADED do
        task.wait(0.5)
        pcall(flowTick)
    end
end)

                                                                        
local function tokensNow()
    local a = App()
    if not a then return 0 end
    local t = type(a.tasks) == "table" and tonumber(a.tasks.tokens)
    if not t and type(a.profile) == "table" then t = tonumber(a.profile.tokens) end
    return t or 0
end
task.spawn(function()
    local backoff = 0
    while not UNLOADED do
        task.wait(legit() and 6 or 2)
        if S.AutoCrate and os.clock() >= backoff then
            pcall(function()
                if tokensNow() < CRATE_PRICE then
                    local r = request({ type = "tasks" })
                    if type(r) == "table" and App() then App().tasks = r end
                    if tokensNow() < CRATE_PRICE then backoff = os.clock() + 30 return end
                end
                local r = request({ type = "openCrate", crate = S.Crate })
                if type(r) == "table" and r.ok then
                    notify("Crate", "Opened a crate.", "Success")
                else
                    backoff = os.clock() + 30
                end
            end)
        end
    end
end)
local function levelOf(xp)
    xp = math.max(0, math.floor(tonumber(xp) or 0))
    local function total(n) local m = n - 1 return 25 * (m * (m + 1) / 2 + m) end
    local n = 1
    while total(n + 1) <= xp and n < 10000 do n = n + 1 end
    return n
end

                                                                                  
local function reviewGame(box)
    local g = lastGame
    local a = App()
    local s = a and a.session
    if (not g) and s and supported(s) and #s.ucis > 1 then
        g = { startFen = s.startFen, ucis = table.clone(s.ucis), sans = table.clone(s.sans or {}), myColor = s.myColor }
    end
    if not g or #g.ucis < 2 then notify("Review", "Finish a game first.", "Warning") return end
    if not M.Bot then notify("Review", "The engine isn't available here.", "Error") return end
    local n = #g.ucis
    local scores = {}
    for i = 0, n do
        local mv = {}
        for j = 1, i do mv[j] = g.ucis[j] end
        local r = analyse(g.startFen, mv, S.ReviewTime, 14)
        scores[i] = r and cpOf(r) or (scores[i - 1] or 0)
        if i % 4 == 0 then pcall(function() box:SetDesc(string.format("Reviewing... %d/%d", i, n)) end) end
        task.wait()
        if UNLOADED then return end
    end
    local first = 1
    if type(g.startFen) == "string" and string.split(g.startFen, " ")[2] == "b" then first = -1 end
    local side = { [1] = { acc = 0, n = 0, b = 0, m = 0, i = 0, worst = nil, wl = 0 },
        [-1] = { acc = 0, n = 0, b = 0, m = 0, i = 0, worst = nil, wl = 0 } }
    for i = 1, n do
        local mover = (i % 2 == 1) and first or -first
        local before, after = scores[i - 1] * mover, scores[i] * mover
        local loss = math.max(0, before - after)
        local wb, wa = winPct(before), winPct(after)
        local acc = wa >= wb and 100 or math.clamp(103.1668 * math.exp(-0.04354 * (wb - wa)) - 3.1669, 0, 100)
        local t = side[mover]
        t.acc, t.n = t.acc + acc, t.n + 1
        if loss >= 300 then t.b = t.b + 1 elseif loss >= 120 then t.m = t.m + 1 elseif loss >= 60 then t.i = t.i + 1 end
        if loss > t.wl then
            local num = math.floor((i + (first == 1 and 1 or 2)) / 2)
            local mark = loss >= 300 and "??" or (loss >= 120 and "?" or "?!")
            t.wl = loss
            t.worst = string.format("%d%s %s%s (-%.1f)", num, mover == 1 and "." or "...", tostring(g.sans[i] or g.ucis[i]), mark, loss / 100)
        end
    end
    local function line(c, label)
        local t = side[c]
        local acc = t.n > 0 and t.acc / t.n or 0
        return string.format("%s: %.1f%%  |  %d blunders, %d mistakes, %d inaccuracies%s", label, acc, t.b, t.m, t.i,
            t.worst and ("\n   worst: " .. t.worst) or "")
    end
    local me = g.myColor
    local wl = me == 1 and "You (White)" or (me == -1 and "Opponent (White)" or "White")
    local bl = me == -1 and "You (Black)" or (me == 1 and "Opponent (Black)" or "Black")
    pcall(function() box:SetDesc(line(1, wl) .. "\n" .. line(-1, bl)) end)
end

                                                                               
local function isStaff(plr)
    if ADMINS[plr.UserId] then return true end
    local ids = Chess and Chess:GetAttribute("ModIds")
    if type(ids) == "string" then
        for num in ids:gmatch("%d+") do if tonumber(num) == plr.UserId then return true end end
    end
    return false
end
local STOP_ON_STAFF = { "AutoMove", "BotFarm", "AutoSolve", "AutoSprint", "BestArrow", "ThreatArrow", "EvalBar" }
local function onStaff(plr)
    if not S.StaffDetect or UNLOADED or plr == LocalPlayer or not isStaff(plr) then return end
    for _, k in ipairs(STOP_ON_STAFF) do
        if S[k] then S[k] = false if toggles[k] then pcall(function() toggles[k]:Set(false) end) end end
    end
    clearVisuals()
    hideEval()
    notify("Staff", plr.Name .. " is staff. Engine stopped.", "Warning")
    if S.StaffLeave then
        task.wait(0.5)
        LocalPlayer:Kick("Libra Hub: a staff member joined the server.")
    end
end
Players.PlayerAdded:Connect(function(p) task.spawn(onStaff, p) end)
task.spawn(function() for _, p in ipairs(Players:GetPlayers()) do onStaff(p) end end)

                                                                         
task.spawn(function()
    while not UNLOADED do
        task.wait(55)
        if S.AntiAFK and VIM then
            pcall(function()
                VIM:SendKeyEvent(true, Enum.KeyCode.F13, false, game)
                task.wait()
                VIM:SendKeyEvent(false, Enum.KeyCode.F13, false, game)
            end)
        end
    end
end)
LocalPlayer.Idled:Connect(function()
    if not S.AntiAFK or UNLOADED then return end
    pcall(function() VirtualUser:CaptureController() VirtualUser:ClickButton2(Vector2.new()) end)
end)

                                                                          
local hudGui, hudLabel
local function setHUD(on)
    if on and not hudGui then
        hudGui = Instance.new("ScreenGui")
        hudGui.Name = "LibraRoChess_Stats"
        hudGui.ResetOnSpawn = false
        hudGui.Parent = guiParent
        hudLabel = Instance.new("TextLabel")
        hudLabel.BackgroundColor3 = Color3.fromRGB(15, 15, 20)
        hudLabel.BackgroundTransparency = 0.35
        hudLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
        hudLabel.Font = Enum.Font.GothamMedium
        hudLabel.TextSize = 13
        hudLabel.TextXAlignment = Enum.TextXAlignment.Left
        hudLabel.Size = UDim2.fromOffset(230, 118)
        hudLabel.Position = UDim2.new(1, -240, 0.3, 0)
        hudLabel.Parent = hudGui
        local pad = Instance.new("UIPadding")
        pad.PaddingLeft = UDim.new(0, 8)
        pad.Parent = hudLabel
        Instance.new("UICorner", hudLabel).CornerRadius = UDim.new(0, 8)
    elseif not on and hudGui then
        hudGui:Destroy()
        hudGui, hudLabel = nil, nil
    end
end
onUnload(function() setHUD(false) end)
task.spawn(function()
    while not UNLOADED do
        task.wait(1)
        if hudLabel then
            pcall(function()
                local a = App()
                local prof = a and a.profile or {}
                local rt = type(prof.ratings) == "table" and prof.ratings[S.TC]
                local rating = type(rt) == "table" and (rt.r or rt.rating) or "?"
                hudLabel.Text = string.format("LIBRA Stats\nEval: %s  (depth %s)\nBest: %s\nRecord: %dW %dL %dD\nPuzzles: %d\nTokens: %s  Level: %s\nRating (%s): %s",
                    tostring(stats.eval or "?"), tostring(stats.depth or 0), tostring(stats.best or "-"),
                    stats.w, stats.l, stats.d, stats.puzzles, tostring(tokensNow()),
                    prof.xp and tostring(levelOf(prof.xp)) or "?", S.TC, tostring(rating))
            end)
        end
    end
end)

                                                                        
local function hop()
    local okH, res = pcall(function()
        return HttpService:JSONDecode(game:HttpGet("https://games.roblox.com/v1/games/" .. game.PlaceId .. "/servers/Public?sortOrder=Asc&limit=100"))
    end)
    for _, sv in ipairs(okH and res and res.data or {}) do
        if sv.id ~= game.JobId and sv.playing < sv.maxPlayers then
            pcall(function() TeleportService:TeleportToPlaceInstance(game.PlaceId, sv.id, LocalPlayer) end)
            return
        end
    end
    notify("Servers", "No other server found.", "Warning")
end

                                                                                                        
local lastSaved = nil
local function saveSettings()
    if not writefile then return end
    local snap, data
    if S.RememberSettings then
        local keys = {}
        for k in pairs(S) do table.insert(keys, k) end
        table.sort(keys)
        local parts = {}
        for _, k in ipairs(keys) do table.insert(parts, k .. "=" .. tostring(S[k])) end
        snap, data = table.concat(parts, ";"), S
    else
        snap, data = "off", { RememberSettings = false }
    end
    if snap == lastSaved then return end
    lastSaved = snap
    pcall(function() writefile(SETTINGS_FILE, HttpService:JSONEncode(data)) end)
end
task.spawn(function()
    while not UNLOADED do
        task.wait(1)
        if not UNLOADED then pcall(saveSettings) end
    end
end)

local reexecQueued = false
local function queueReexecute()
    local queueKey = tostring(game.PlaceId) .. ":" .. tostring(game.JobId)
    if genv.LIBRA_QUEUED_JOB_ROCHESS == queueKey then
        reexecQueued = true
        return true
    end
    if reexecQueued then return true end
    local q = queue_on_teleport or (syn and syn.queue_on_teleport) or (fluxus and fluxus.queue_on_teleport)
    if not q then
        notify("Auto Re-execute", "Your executor has no queue_on_teleport.", "Warning")
        return false
    end
    local loader
    if SCRIPT_URL ~= "" then
        loader = 'loadstring(game:HttpGet("' .. SCRIPT_URL .. '"))()'
    elseif SELF_SOURCE then
        local eq = "="
        while string.find(SELF_SOURCE, "]" .. eq .. "]", 1, true) do eq = eq .. "=" end
        loader = "local genv = getgenv and getgenv() or _G "
            .. "genv.LIBRA_SRC_ROCHESS = [" .. eq .. "[\n" .. SELF_SOURCE .. "]" .. eq .. "] "
            .. "local f = loadstring(genv.LIBRA_SRC_ROCHESS) if f then f() end"
    else
        notify("Auto Re-execute", "Run the hub from the wrapper file or set SCRIPT_URL.", "Warning")
        return false
    end
    local code = 'if not game:IsLoaded() then game.Loaded:Wait() end '
        .. 'if isfile and isfile("' .. REEXEC_FILE .. '") and readfile("' .. REEXEC_FILE .. '") == "0" then return end '
        .. loader
    local ok = pcall(q, code)
    if ok then
        reexecQueued = true
        genv.LIBRA_QUEUED_JOB_ROCHESS = queueKey
    end
    return ok
end

local function supportText()
    return string.format("Game client: %s\nEngine: %s\nRemotes: %s\nMove input: %s\nButtons: %s",
        M.App and "Found" or "Missing (engine features off)",
        M.Bot and "Found" or "Missing",
        Net.Action and "Found" or "Waiting",
        VIM and "Yes" or "No input events",
        (firesignal and "firesignal") or (getconnections and "getconnections") or (VIM and "clicks") or "No")
end

local function debugReport()
    local L = {}
    local function add(s) table.insert(L, s) end
    add("PlaceId " .. tostring(game.PlaceId) .. "  JobId " .. tostring(game.JobId))
    add(supportText())
    pcall(function()
        local a = App()
        local s = a and a.session
        if s then
            add(string.format("Session: kind=%s over=%s plies=%s myColor=%s variant=%s supported=%s myTurn=%s",
                tostring(s.kind), tostring(s.over), tostring(type(s.ucis) == "table" and #s.ucis or "?"),
                tostring(s.myColor), tostring(s.variant), tostring(supported(s)), tostring(myTurn(s))))
        else
            add("Session: none")
        end
    end)
    add(string.format("Engine: eval=%s best=%s depth=%s source=%s searchHook=%s promoHook=%s",
        tostring(stats.eval or "?"), tostring(stats.best or "-"), tostring(stats.depth or 0), tostring(stats.source or "?"),
        tostring(hookedBot ~= nil), tostring(hookedBoard ~= nil)))
    add(string.format("Mode=%s Engine=%s Strength=%s Humanize=%s%% Delay=%s Think=%s Depth=%s",
        tostring(S.Mode), tostring(S.EngineBot), tostring(S.StrengthElo), tostring(S.Humanize),
        tostring(S.Delay), tostring(S.Think), tostring(S.Depth)))
    local text = table.concat(L, "\n")
    print(text)
    local cb = setclipboard or toclipboard or (syn and syn.write_clipboard)
    if cb then pcall(cb, text) notify("Debug", "Debug info copied to the clipboard.", "Info")
    else notify("Debug", "Debug info printed to the console (F9).", "Info") end
end

                                                                                                 
if UNLOADED then return end

local OBSIDIAN_URL = "https://raw.githubusercontent.com/deividcomsono/Obsidian/refs/heads/main/Library.lua"
local Library
local loaded, libraryResult = pcall(function()
    local librarySource = game:HttpGet(OBSIDIAN_URL)
    local libraryChunk, compileError = loadstring(librarySource)
    assert(type(libraryChunk) == "function", compileError or "Obsidian source did not compile")
    return libraryChunk()
end)
if loaded then Library = libraryResult end
if type(Library) ~= "table" or type(Library.CreateWindow) ~= "function" then
    warn("[Libra] Obsidian UI failed to load: " .. tostring(libraryResult))
    return
end

                                                                               
Library.Scheme.BackgroundColor = Color3.fromRGB(17, 18, 22)
Library.Scheme.MainColor = Color3.fromRGB(24, 25, 30)
Library.Scheme.AccentColor = Color3.fromRGB(168, 255, 96)
Library.Scheme.OutlineColor = Color3.fromRGB(48, 51, 58)
Library.Scheme.FontColor = Color3.fromRGB(240, 242, 245)
Library.Scheme.Font = Font.fromEnum(Enum.Font.Gotham)
Library.ShowCustomCursor = false
Library.ForceCheckbox = false
Library.ShowToggleFrameInKeybinds = true

local Window = Library:CreateWindow({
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

onUnload(function()
    pcall(function() Library:Unload() end)
end)

notifyFn = function(title, description, kind)
    local detail = (description and description ~= "") and tostring(description) or ""
    local ok, err = pcall(function()
        Library:Notify({
            Title = tostring(title or "Libra"),
            Description = detail,
            Time = 4,
        })
    end)
    if not ok then warn("[Libra] Notification error: " .. tostring(err)) end
end

local tabs = {}
local function addTab(name, icon)
    local tab = Window:AddTab(name, icon)
    local box = tab:AddLeftGroupbox(name .. " controls")
    tabs[name] = { Tab = tab, Group = box }
    return box
end

local function addHeader(parent, title)
    return parent:AddLabel({
        Text = tostring(title),
        DoesWrap = true,
        Size = 18,
    })
end

local function addSection(parent, title)
    parent:AddDivider()
    return parent:AddLabel({
        Text = tostring(title),
        DoesWrap = true,
        Size = 14,
    })
end

                                                                                            
local function addToggle(parent, flag, title, desc, callback)
    local syncing = false
    local control = parent:AddToggle("Libra_" .. flag, {
        Text = tostring(title),
        Tooltip = desc and tostring(desc) or nil,
        Default = S[flag] and true or false,
        Callback = function(value)
            S[flag] = value and true or false
            if not syncing and callback then
                task.spawn(function() pcall(callback, S[flag]) end)
            end
        end,
    })

    local obj = { Control = control }
    function obj:Set(value, silent)
        local nextValue = value and true or false
        S[flag] = nextValue
        syncing = true
        pcall(function() control:SetValue(nextValue) end)
        syncing = false
        if not silent and callback then
            task.spawn(function() pcall(callback, nextValue) end)
        end
    end
    toggles[flag] = obj
    return obj
end

local function optionForValue(options, value)
    for _, option in ipairs(options) do
        if option.value == value then return option end
    end
    if type(value) == "number" then
        local nearest, nearestDistance
        for _, option in ipairs(options) do
            if type(option.value) == "number" then
                local distance = math.abs(option.value - value)
                if not nearestDistance or distance < nearestDistance then
                    nearest, nearestDistance = option, distance
                end
            end
        end
        return nearest
    end
    return options[1]
end

                                                                                           
local function addCycle(parent, flag, title, options, callback)
    local labels = {}
    local valueByLabel = {}
    for _, option in ipairs(options) do
        local label = tostring(option.label)
        table.insert(labels, label)
        valueByLabel[label] = option.value
    end

    local initial = optionForValue(options, S[flag]) or options[1]
    if not initial then return nil end
    local syncing = false
    local control = parent:AddDropdown("Libra_" .. flag, {
        Text = tostring(title),
        Values = labels,
        Default = tostring(initial.label),
        Multi = false,
        Searchable = #labels > 8,
        Callback = function(selectedLabel)
            if valueByLabel[selectedLabel] == nil then return end
            local selectedValue = valueByLabel[selectedLabel]
            S[flag] = selectedValue
            if not syncing and callback then
                task.spawn(function() pcall(callback, selectedValue) end)
            end
        end,
    })

    local obj = { Control = control }
    function obj:Set(value, silent)
        local option = optionForValue(options, value) or options[1]
        if not option then return end
        S[flag] = option.value
        syncing = true
        pcall(function() control:SetValue(tostring(option.label)) end)
        syncing = false
        if not silent and callback then
            task.spawn(function() pcall(callback, option.value) end)
        end
    end
    cycles[flag] = obj
    return obj
end

                                                                                                
local function addSlider(parent, flag, title, values, suffix, callback)
    if type(values) ~= "table" or #values == 0 then return nil end
    local minimum, maximum = values[1], values[#values]

    local function nearestValue(raw)
        local numeric = tonumber(raw) or tonumber(S[flag]) or minimum
        local best, bestDistance = values[1], math.huge
        for _, candidate in ipairs(values) do
            local distance = math.abs(candidate - numeric)
            if distance < bestDistance then
                best, bestDistance = candidate, distance
            end
        end
        return best
    end

    local initial = nearestValue(S[flag])
    local syncing = false
    local control
    control = parent:AddSlider("Libra_" .. flag, {
        Text = tostring(title),
        Default = initial,
        Min = minimum,
        Max = maximum,
        Rounding = 0,
        Suffix = suffix or "",
        Callback = function(rawValue)
            if syncing then return end
            local selected = nearestValue(rawValue)
            S[flag] = selected
            if selected ~= rawValue then
                syncing = true
                pcall(function() control:SetValue(selected) end)
                syncing = false
            end
            if callback then
                task.spawn(function() pcall(callback, selected) end)
            end
        end,
    })

    local obj = { Control = control }
    function obj:Set(value, silent)
        local selected = nearestValue(value)
        S[flag] = selected
        syncing = true
        pcall(function() control:SetValue(selected) end)
        syncing = false
        if not silent and callback then
            task.spawn(function() pcall(callback, selected) end)
        end
    end
    sliders[flag] = obj
    return obj
end

local function addButton(parent, title, desc, callback)
    local text = desc and desc ~= "" and (tostring(title) .. "  |  " .. tostring(desc)) or tostring(title)
    return parent:AddButton({
        Text = text,
        Func = function()
            if callback then task.spawn(function() pcall(callback) end) end
        end,
    })
end

local function addInfo(parent, title, initialText)
    local label = parent:AddLabel({
        Text = tostring(title) .. "\n" .. tostring(initialText or ""),
        DoesWrap = true,
    })
    local obj = {}
    function obj:SetDesc(value)
        label:SetText(tostring(title) .. "\n" .. tostring(value))
    end
    function obj:SetText(value)
        label:SetText(tostring(value))
    end
    obj:SetDesc(initialText or "")
    return obj
end

local function addInput(parent, title, placeholder, callback)
    return parent:AddInput("Libra_" .. tostring(title):gsub("%W", ""), {
        Text = tostring(title),
        Placeholder = tostring(placeholder or ""),
        Default = "",
        Numeric = false,
        Finished = true,
        Callback = function(value)
            if callback then task.spawn(function() pcall(callback, value) end) end
        end,
    })
end

                                                                                                                                 
local modeBox
local function modeText(mode)
    return mode == "Blatant" and "Blatant: instant best moves every time."
        or "Legit: human timing, mostly top moves."
end
local function applyMode(mode)
    local p = PRESETS[mode]
    if not p then return end
    S.Mode = mode
    for k, v in pairs(p) do
        S[k] = v
        if cycles[k] then pcall(function() cycles[k]:Set(v, true) end)
        elseif sliders[k] then pcall(function() sliders[k]:Set(v, true) end)
        elseif toggles[k] then pcall(function() toggles[k]:Set(v, true) end) end
    end
    if modeBox then pcall(function() modeBox:SetDesc(modeText(mode)) end) end
    notify("Mode", mode .. " applied.", mode == "Legit" and "Success" or "Warning")
end

local EXCL = { "AutoQueue", "BotFarm", "AutoNext", "AutoSprint" }
local function exclusive(k)
    for _, other in ipairs(EXCL) do
        if other ~= k and S[other] then
            S[other] = false
            if toggles[other] then pcall(function() toggles[other]:Set(false, true) end) end
        end
    end
end
local function modeToggle(parent, key, title, desc)
    return addToggle(parent, key, title, desc, function(value)
        if value then exclusive(key) end
    end)
end

local KEEP = { Notifs = true, AntiAFK = true, Book = true, AutoQueen = true, Panic = true, StaffDetect = true,
    HumanDelay = true, StaffLeave = true, RememberSettings = true, AutoReexec = true }
local function panic(quiet)
    for key, value in pairs(S) do
        if type(value) == "boolean" and value and not KEEP[key] and toggles[key] then
            S[key] = false
            pcall(function() toggles[key]:Set(false, true) end)
        end
    end
    clearVisuals()
    hideEval()
    setHUD(false)
    if not quiet then notify("Panic", "Optional features are off.", "Warning") end
end

unload = function()
    if UNLOADED then return end
    pcall(panic, true)
    pcall(function() if writefile then writefile(REEXEC_FILE, "0") end end)
    shutdown()
end

                                                                             
local function numOpts(list, suffix)
    local out = {}
    for _, value in ipairs(list) do
        table.insert(out, { label = tostring(value) .. (suffix or ""), value = value })
    end
    return out
end
local OPT = {
    Delay = numOpts({ 0, 0.05, 0.1, 0.25, 0.5, 1, 2 }, "s"),
    Think = numOpts({ 0.2, 0.5, 1, 1.5, 2, 3, 6 }, "s"),
    Depth = numOpts({ 6, 10, 14, 18, 22, 26, 30 }),
    MinThink = numOpts({ 0, 0.3, 0.8, 1.5, 3, 5 }, "s"),
    MaxThink = numOpts({ 3, 6, 12, 20, 40 }, "s"),
    PanicSec = numOpts({ 5, 10, 20, 30, 60 }, "s"),
    DrawAt = numOpts({ 0.5, 1, 1.5, 2, 3, 5, 9 }, " pawns"),
    ReviewTime = numOpts({ 0.05, 0.15, 0.3, 0.6, 1 }, "s"),
    PuzzleDelay = numOpts({ 0, 0.5, 1, 2.5, 5, 10 }, "s"),
    PuzzleThink = numOpts({ 0.3, 0.7, 1.5, 3, 6 }, "s"),
    FarmWait = numOpts({ 0, 0.5, 1, 2, 4, 8, 15 }, "s"),
}
local TC_OPTS, BOT_OPTS, CRATE_OPTS = {}, {}, {}
for _, tc in ipairs(TCS) do table.insert(TC_OPTS, { label = tc, value = tc }) end
for _, bot in ipairs(BOTS) do table.insert(BOT_OPTS, { label = bot[2], value = bot[1] }) end
for _, crate in ipairs(CRATES) do table.insert(CRATE_OPTS, { label = crate[2], value = crate[1] }) end
local COLOR_OPTS = {
    { label = "White", value = "White" }, { label = "Black", value = "Black" }, { label = "Random", value = "Random" },
}
local MODE_OPTS = { { label = "Legit", value = "Legit" }, { label = "Blatant", value = "Blatant" } }

                                                                                  
local f_en = addTab("Engine", "cpu")
addHeader(f_en, "Libra Engine")
addSection(f_en, "Mode")
addCycle(f_en, "Mode", "Mode", MODE_OPTS, applyMode)
addCycle(f_en, "Delay", "Action Delay", OPT.Delay)
modeBox = addInfo(f_en, "Current Mode", modeText(S.Mode))
addSection(f_en, "Engine Selection")
addCycle(f_en, "EngineBot", "Move Engine", {
    { label = "Libra Local", value = "Libra" },
    { label = "Stockfish API", value = "Stockfish" },
})
addToggle(f_en, "AutoMove", "Auto Move", "Plays the selected engine's move")
addCycle(f_en, "Think", "Think Time", OPT.Think)
addCycle(f_en, "Depth", "Max Depth", OPT.Depth)
local HUMANIZE_VALUES = {}
for value = 0, 100, 5 do table.insert(HUMANIZE_VALUES, value) end
addSlider(f_en, "Humanize", "Humanize", HUMANIZE_VALUES, "%")
addSlider(f_en, "StrengthElo", "Target ELO", { 1, 500, 700, 1240, 1350, 1600, 2800 }, " ELO")
addSection(f_en, "Position Evaluation")
local EvaluationPanel = addInfo(f_en, "Live Evaluation", "Waiting for a position...")
addToggle(f_en, "EvalIndicator", "Evaluation Indicator", "Shows White-perspective score, best move and search depth")
addToggle(f_en, "Book", "Opening Book", "Instant natural moves in the opening")
addToggle(f_en, "AutoQueen", "Auto Promote", "Always promotes to a queen")
addSection(f_en, "Human Play")
addToggle(f_en, "HumanDelay", "Human Timing", "Thinks like a human on the clock")
addCycle(f_en, "MinThink", "Min Think", OPT.MinThink)
addCycle(f_en, "MaxThink", "Max Think", OPT.MaxThink)
addToggle(f_en, "Panic", "Clock Panic", "Moves instantly when time is low")
addCycle(f_en, "PanicSec", "Panic Seconds", OPT.PanicSec)
addInfo(f_en, "Search note", "Target ELO adjusts search depth, time allocation and allowed move loss. It is a target profile, not a guaranteed rating.")
addInfo(f_en, "Tip", "Right Shift opens or hides the Libra window.")
addSection(f_en, "Visuals")
addToggle(f_en, "BestArrow", "Best Move Arrow", "Draws the engine's move", function(value)
    if not value then setArrow(ARROW_BEST, nil) end
end)
addToggle(f_en, "ThreatArrow", "Threat Arrow", "Shows what your opponent threatens", function(value)
    if not value then setArrow(ARROW_THREAT, nil) end
end)
addToggle(f_en, "EvalBar", "Eval Bar", "Who's winning and by how much", function(value)
    if not value then hideEval() end
end)
addToggle(f_en, "Everywhere", "Engine Everywhere", "Also in puzzles, spectating, analysis")

local f_gm = addTab("Games", "swords")
addHeader(f_gm, "Games")
addSection(f_gm, "Matchmaking")
modeToggle(f_gm, "AutoQueue", "Auto Queue", "Joins rated games back to back")
addCycle(f_gm, "TC", "Time Control", TC_OPTS)
addToggle(f_gm, "AutoRematch", "Auto Rematch", "Asks for and accepts rematches")
addToggle(f_gm, "AutoChallenge", "Auto Accept Challenges", "Accepts every challenge")
addToggle(f_gm, "SmartDraw", "Smart Draws", "Takes draws losing, refuses winning")
addCycle(f_gm, "DrawAt", "Accept Draw Below", OPT.DrawAt)
addSection(f_gm, "Review")
addCycle(f_gm, "ReviewTime", "Review Time", OPT.ReviewTime)
local reviewBox
addButton(f_gm, "Review Last Game", "Accuracy, blunders and mistakes", function()
    reviewGame(reviewBox)
end)
reviewBox = addInfo(f_gm, "Review", "Finish a game, then press Review.")

local f_pz = addTab("Puzzles", "puzzle")
addHeader(f_pz, "Puzzles")
addSection(f_pz, "Puzzles")
addToggle(f_pz, "AutoSolve", "Auto Solve Puzzles", "Plays every puzzle move for you")
modeToggle(f_pz, "AutoNext", "Auto Next Puzzle", "Opens the next puzzle when done")
addCycle(f_pz, "PuzzleDelay", "Puzzle Delay", OPT.PuzzleDelay)
addCycle(f_pz, "PuzzleThink", "Puzzle Think Time", OPT.PuzzleThink)
addSection(f_pz, "Sprint")
modeToggle(f_pz, "AutoSprint", "Auto Puzzle Sprint", "Starts and solves Sprint runs")
addInfo(f_pz, "Sprint Mode", "Uses the mode picked in Sprint.")

local f_bo = addTab("Bots", "bot")
addHeader(f_bo, "Bots")
addSection(f_bo, "Bot Farm")
modeToggle(f_bo, "BotFarm", "Bot Farm", "Starts another selected game after the previous bot game ends")
addCycle(f_bo, "BotId", "Opponent Bot", BOT_OPTS)
addCycle(f_bo, "BotColor", "Play As", COLOR_OPTS)
addCycle(f_bo, "FarmWait", "Farm Wait", OPT.FarmWait)

local f_rw = addTab("Rewards", "gift")
addHeader(f_rw, "Rewards")
addSection(f_rw, "Crates")
addToggle(f_rw, "AutoCrate", "Auto Open Crates", "Opens a crate whenever you can")
addCycle(f_rw, "Crate", "Crate", CRATE_OPTS)
addSection(f_rw, "Codes")
local codeText = ""
addInput(f_rw, "Code", "Enter code", function(value)
    codeText = tostring(value)
end)
addButton(f_rw, "Redeem Code", "Redeems the code you entered", function()
    if codeText == "" then return end
    local result = request({ type = "redeemCode", code = codeText })
    if type(result) == "table" and result.ok then
        notify("Code", "Redeemed " .. tostring(result.code or codeText) .. "!", "Success")
    else
        notify("Code", type(result) == "table" and tostring(result.reason or result.msg or "Didn't work.") or "No answer.", "Warning")
    end
end)
addSection(f_rw, "Learn")
addButton(f_rw, "Complete All Lessons", "Marks every Learn lesson as done", function()
    notify("Learn", "Marking " .. #LESSONS .. " lessons...", "Info")
    for _, lessonId in ipairs(LESSONS) do
        if UNLOADED then return end
        request({ type = "learnDone", id = lessonId })
        task.wait(pace(0.15))
    end
    notify("Learn", "All lessons marked done.", "Success")
end)

local f_st = addTab("Settings", "settings")
addHeader(f_st, "Settings")
addSection(f_st, "View")
addToggle(f_st, "StatsHUD", "Stats HUD", "Eval, record and tokens on screen", function(value)
    setHUD(value)
end)
addSection(f_st, "Safety")
addToggle(f_st, "StaffDetect", "Staff Detector", "Warns you and stops the engine")
addToggle(f_st, "StaffLeave", "Leave On Staff", "Leaves the server when staff join")
addSection(f_st, "Script")
addToggle(f_st, "RememberSettings", "Remember Settings", "Keeps settings between sessions", function(enabled)
    if enabled and not (writefile and readfile) then
        notify("Remember Settings", "This executor cannot save files.", "Warning")
        if toggles.RememberSettings then toggles.RememberSettings:Set(false, true) end
        return
    end
    lastSaved = nil
    saveSettings()
    notify("Remember Settings", enabled and "Settings will be remembered." or "Settings will not be remembered.", "Info")
end)
addToggle(f_st, "AutoReexec", "Auto Re-execute", "Runs Libra again after a teleport", function(enabled)
    pcall(function() if writefile then writefile(REEXEC_FILE, enabled and "1" or "0") end end)
    if enabled then queueReexecute() end
end)
addToggle(f_st, "AntiAFK", "Anti AFK", "Stops the idle kick")
addToggle(f_st, "Notifs", "Notifications", "Shows Libra notifications")
addSection(f_st, "Tools")
addButton(f_st, "Panic", "Turns optional features off", function() panic() end)
addButton(f_st, "Copy Debug Info", "Copies the current support report", debugReport)
addButton(f_st, "Hide Menu", "Right Shift also toggles visibility", function()
    pcall(function() Library:Toggle(false) end)
end)
addButton(f_st, "Rejoin Server", nil, function()
    pcall(saveSettings)
    TeleportService:TeleportToPlaceInstance(game.PlaceId, game.JobId, LocalPlayer)
end)
addButton(f_st, "Server Hop", "Joins a different server", function()
    pcall(saveSettings)
    hop()
end)
addButton(f_st, "Unload UI", "Stops the script and closes the menu", function()
    unload()
end)
addSection(f_st, "Your executor")
local supBox = addInfo(f_st, "Support", supportText())
task.spawn(function()
    while not UNLOADED do
        task.wait(5)
        bindNet()
        pcall(function() supBox:SetDesc(supportText()) end)
    end
end)

local LiveStatusPanel = addInfo(f_en, "Engine Status", "Waiting for engine data...")
task.spawn(function()
    while not UNLOADED do
        pcall(function()
            local evalBody
            if stats.searching then
                evalBody = "Analyzing current position...\nPrevious evaluation is cleared until this search completes."
            elseif stats.whiteCp ~= nil or stats.mateWhite ~= nil or stats.eval == "Checkmate" then
                local advantage
                if stats.mateWhite then
                    advantage = (stats.mateWhite > 0 and "White forced mate" or "Black forced mate")
                        .. " in " .. tostring(math.abs(stats.mateWhite))
                elseif stats.eval == "Checkmate" then
                    advantage = "Checkmate"
                else
                    advantage = math.abs(stats.whiteCp) < 8 and "Approximately equal"
                        or (stats.whiteCp > 0 and "White advantage" or "Black advantage")
                end
                local winLine = stats.mateWhite and "Win estimate: mate detected"
                    or string.format("White win estimate: %.0f%%", winPct(stats.whiteCp or 0))
                evalBody = string.format(
                    "Eval (White POV): %s\n%s\n%s\nBest: %s | Depth: %d\nEngine: %s",
                    tostring(stats.eval or "?"), advantage, winLine,
                    tostring(stats.best or "-"), tonumber(stats.depth) or 0,
                    tostring(stats.source or "Unknown"))
            else
                evalBody = tostring(stats.status or "Waiting for a position")
            end
            EvaluationPanel:SetDesc(evalBody)
            LiveStatusPanel:SetDesc(string.format("%s\nBest: %s | Depth: %d\nRecord: %dW %dL %dD",
                tostring(stats.status or "Idle"), tostring(stats.best or "-"), tonumber(stats.depth) or 0,
                stats.w, stats.l, stats.d))
        end)
        task.wait(0.35)
    end
end)

if S.StatsHUD then setHUD(true) end
if S.AutoReexec then task.spawn(queueReexecute) end

if not M.App or not M.Bot then
    notify("Libra", "Engine features need getgc or require. Other available features remain loaded.", "Warning")
end
notify("Libra", "Loaded in " .. tostring(S.Mode) .. " mode. Right Shift toggles the Obsidian menu.", "Success")
]=]
genv.LIBRA_SRC_ROCHESS = SRC
local fn, err = loadstring(SRC)
if not fn then warn("Libra Hub failed to load: " .. tostring(err)) return end
fn()
