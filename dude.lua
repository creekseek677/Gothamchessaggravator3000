local CLEANUP_REGISTRY_KEY = "__MOVE_ASSIST_CLEANUP"
local ExecutorEnv = nil
local SharedEnv = nil
pcall(function()
    local Candidate = getgenv()
    if type(Candidate) == "table" then ExecutorEnv = Candidate end
end)
pcall(function()
    if type(shared) == "table" then SharedEnv = shared end
end)
local AlreadyCalledCleanup = {}
local function RunRegisteredCleanup(Environment)
    if type(Environment) ~= "table" then return end
    local Previous = rawget(Environment, CLEANUP_REGISTRY_KEY)
    if type(Previous) == "function" and not AlreadyCalledCleanup[Previous] then
        AlreadyCalledCleanup[Previous] = true
        pcall(Previous)
    end
    pcall(function()
        if rawget(Environment, CLEANUP_REGISTRY_KEY) == Previous then
            Environment[CLEANUP_REGISTRY_KEY] = nil
        end
    end)
end
RunRegisteredCleanup(ExecutorEnv)
RunRegisteredCleanup(SharedEnv)

local App = require(game.ReplicatedStorage.ChessClient.App)
local Engine = require(game.ReplicatedStorage.Chess.Engine)

--// Independent local chess engine ------------------------------------------
-- A separate Luau alpha-beta engine (not another Stockfish wrapper).
-- Kept inside this LocalScript so no extra ModuleScript is required.
local SecondaryEngine = (function()
--[[
ROBOT ENGINE v2.1 · Distilled NNUE + Independent AlphaBeta
Standalone chess engine core for Luau / Roblox.

API:
    local Engine = require(path.CommandingEngine)
    local result = Engine.Analyze(fen, {Depth = 4, NodeLimit = 120000})
    print(result.BestMove, result.Score, result.Depth, table.concat(result.PV, " "))

Returns UCI moves (e2e4, e7e8q). Scores are centipawns from the side-to-move
perspective at the root: positive is good for the player whose turn it is.

This module does not inspect a third-party game's private board or remotes.
Pass it a FEN obtained from a board reader you are authorized to use.
]]

local PersistentTT = {}
local PersistentTTOrder = {}
local PERSISTENT_TT_LIMIT = 6000
local SearchHeuristics = {History={}, Killers={}, CounterMoves={}, Searches=0}
local ENGINE_RELEASE_VERSION = "20x-release-candidate-6-brilliant-bullet-sacrifice-search-plus"
local Engine = {}
local NNUEModel = {} -- bundled quantized model and incremental accumulator hooks

local function clearPersistentTT()
    local removed = 0
    for _ in pairs(PersistentTT) do removed = removed + 1 end
    PersistentTT = {}
    PersistentTTOrder = {}
    return removed
end

function Engine.ClearPersistentTT()
    local removed = clearPersistentTT()
    return {Cleared=removed, Remaining=0}
end

function Engine.GetPersistentTTStatus()
    local entries = 0
    for _ in pairs(PersistentTT) do entries = entries + 1 end
    return {Entries=entries, Capacity=PERSISTENT_TT_LIMIT}
end

function Engine.ClearSearchHeuristics()
    SearchHeuristics.History={}
    SearchHeuristics.Killers={}
    SearchHeuristics.CounterMoves={}
    SearchHeuristics.Searches=0
    return true
end

function Engine.GetSearchHeuristicStatus()
    local historyCount,counterCount,killerCount=0,0,0
    for _ in pairs(SearchHeuristics.History) do historyCount=historyCount+1 end
    for _ in pairs(SearchHeuristics.CounterMoves) do counterCount=counterCount+1 end
    for _ in pairs(SearchHeuristics.Killers) do killerCount=killerCount+1 end
    return {Searches=SearchHeuristics.Searches,HistoryEntries=historyCount,
        CounterMoveEntries=counterCount,KillerPlyEntries=killerCount}
end

-- Improved local search: iterative deepening, PVS/LMR, guarded null-move pruning,
-- mate-distance-aware transpositions, repetition draws, and richer positional terms.
-- Session-persistent transposition knowledge. Mate scores are deliberately not
-- persisted because their ply-relative values need root-distance normalization.
local INF, MATE = 1000000, 900000
local VALUE = {p = 100, n = 320, b = 335, r = 500, q = 900, k = 20000}
-- RoBot borrows the piece-square evaluation concept from the helper
-- script supplied in chat, with an 0x88-to-64-square index conversion.
local PST = {
    p = {0,0,0,0,0,0,0,0, 50,50,50,50,50,50,50,50, 10,10,20,30,30,20,10,10, 5,5,10,25,25,10,5,5, 0,0,0,20,20,0,0,0, 5,-5,-10,0,0,-10,-5,5, 5,10,10,-20,-20,10,10,5, 0,0,0,0,0,0,0,0},
    n = {-50,-40,-30,-30,-30,-30,-40,-50, -40,-20,0,0,0,0,-20,-40, -30,0,10,15,15,10,0,-30, -30,5,15,20,20,15,5,-30, -30,0,15,20,20,15,0,-30, -30,5,10,15,15,10,5,-30, -40,-20,0,5,5,0,-20,-40, -50,-40,-30,-30,-30,-30,-40,-50},
    b = {-20,-10,-10,-10,-10,-10,-10,-20, -10,0,0,0,0,0,0,-10, -10,0,5,10,10,5,0,-10, -10,5,5,10,10,5,5,-10, -10,0,10,10,10,10,0,-10, -10,10,10,10,10,10,10,-10, -10,5,0,0,0,0,5,-10, -20,-10,-10,-10,-10,-10,-10,-20},
    r = {0,0,0,0,0,0,0,0, 5,10,10,10,10,10,10,5, -5,0,0,0,0,0,0,-5, -5,0,0,0,0,0,0,-5, -5,0,0,0,0,0,0,-5, -5,0,0,0,0,0,0,-5, -5,0,0,0,0,0,0,-5, 0,0,0,5,5,0,0,0},
    q = {-20,-10,-10,-5,-5,-10,-10,-20, -10,0,0,0,0,0,0,-10, -10,0,5,5,5,5,0,-10, -5,0,5,5,5,5,0,-5, 0,0,5,5,5,5,0,-5, -10,5,5,5,5,5,0,-10, -10,0,5,0,0,0,0,-10, -20,-10,-10,-5,-5,-10,-10,-20},
    k = {-30,-40,-40,-50,-50,-40,-40,-30, -30,-40,-40,-50,-50,-40,-40,-30, -30,-40,-40,-50,-50,-40,-40,-30, -30,-40,-40,-50,-50,-40,-40,-30, -20,-30,-30,-40,-40,-30,-30,-20, -10,-20,-20,-20,-20,-20,-20,-10, 20,20,0,0,0,0,20,20, 20,30,10,0,0,10,30,20},
}
local KNIGHT = {-33,-31,-18,-14,14,18,31,33}
local BISHOP = {-17,-15,15,17}
local ROOK = {-16,-1,1,16}
local KING = {-17,-16,-15,-1,1,15,16,17}
local QUEEN = {-17,-16,-15,-1,1,15,16,17}
local PAWN_CAPTURE = {-1,1}
local ROOK_RIGHTS = {[119]=1,[112]=2,[7]=4,[0]=8}
local function on(s) return s >= 0 and s < 128 and (s % 16) < 8 end
local function color(p)
    if not p or p == "." then return 0 end
    return p == string.upper(p) and 1 or -1
end
local function lower(p) return string.lower(p) end

-- Deterministic 64-bit Zobrist keys (two 32-bit words) for pieces, side,
-- castling rights and en-passant file. No global RNG state is consumed.
local hashSeed = 0x6D2B79F5
local function nextHashWord()
    hashSeed = bit32.bxor(hashSeed, bit32.lshift(hashSeed, 13))
    hashSeed = bit32.bxor(hashSeed, bit32.rshift(hashSeed, 17))
    hashSeed = bit32.bxor(hashSeed, bit32.lshift(hashSeed, 5))
    return hashSeed
end
local function newHashPair() return {a=nextHashWord(), b=nextHashWord()} end
local ZOBRIST = {Piece={}, Castle={}, EnPassant={}, Side=newHashPair()}
for _, piece in ipairs({"P","N","B","R","Q","K","p","n","b","r","q","k"}) do
    ZOBRIST.Piece[piece] = {}
    for square=0,127 do if on(square) then ZOBRIST.Piece[piece][square]=newHashPair() end end
end
for rights=0,15 do ZOBRIST.Castle[rights]=newHashPair() end
for square=0,127 do if on(square) then ZOBRIST.EnPassant[square]=newHashPair() end end

local function computeZobrist(state)
    local h1,h2=0,0
    for square=0,127 do
        if on(square) then
            local piece=state.b[square]
            if piece and piece~="." then
                local key=ZOBRIST.Piece[piece][square]
                h1=bit32.bxor(h1,key.a); h2=bit32.bxor(h2,key.b)
            end
        end
    end
    local castleKey=ZOBRIST.Castle[state.castle]
    h1=bit32.bxor(h1,castleKey.a); h2=bit32.bxor(h2,castleKey.b)
    if state.side==-1 then
        h1=bit32.bxor(h1,ZOBRIST.Side.a); h2=bit32.bxor(h2,ZOBRIST.Side.b)
    end
    if state.ep>=0 then
        local epKey=ZOBRIST.EnPassant[state.ep]
        h1=bit32.bxor(h1,epKey.a); h2=bit32.bxor(h2,epKey.b)
    end
    return h1,h2
end

local function cloneBoard(b)
    local n = {}
    for i = 0, 127 do if on(i) then n[i] = b[i] or "." end end
    return n
end
local function cloneState(s)
    return {b=cloneBoard(s.b), side=s.side, castle=s.castle, ep=s.ep,
        half=s.half, full=s.full, ply=s.ply, hash1=s.hash1, hash2=s.hash2}
end
local function sqName(s)
    return string.char(97 + (s % 16)) .. tostring(8 - math.floor(s / 16))
end
local function sqIndex(name)
    if type(name) ~= "string" or #name ~= 2 then return nil end
    local f = string.byte(name,1) - 97
    local r = tonumber(string.sub(name,2,2))
    if f < 0 or f > 7 or not r or r < 1 or r > 8 then return nil end
    return (8-r)*16+f
end
local attacked

local function parseFEN(fen)
    assert(type(fen) == "string", "FEN must be a string")
    local fields = {}
    for token in string.gmatch(fen, "%S+") do fields[#fields+1] = token end
    assert(#fields >= 4 and #fields <= 6, "FEN must contain four to six fields")
    local placement, turn, castling, ep = fields[1], fields[2], fields[3], fields[4]
    local half, full = fields[5] or "0", fields[6] or "1"
    assert(turn == "w" or turn == "b", "Invalid FEN active color")
    assert(castling == "-" or castling:match("^[KQkq]+$"), "Invalid FEN castling field")
    if castling ~= "-" then
        local seen = {}
        for c in castling:gmatch(".") do
            assert(not seen[c], "Duplicate FEN castling right")
            seen[c] = true
        end
    end
    assert(ep == "-" or ep:match("^[a-h][36]$"), "Invalid FEN en-passant square")
    assert(half:match("^%d+$") and full:match("^%d+$"), "Invalid FEN move counters")
    local halfNumber,fullNumber=tonumber(half),tonumber(full)
    assert(halfNumber and halfNumber>=0 and halfNumber<math.huge and halfNumber%1==0,
        "Invalid FEN halfmove counter")
    assert(fullNumber and fullNumber>=1 and fullNumber<math.huge and fullNumber%1==0,
        "Invalid FEN fullmove counter")
    assert(not placement:match("^/") and not placement:match("/$")
        and not placement:find("//",1,true), "Invalid empty FEN rank")
    local b, row = {}, 0
    for rank in string.gmatch(placement, "[^/]+") do
        local file, previousWasDigit = 0, false
        for c in string.gmatch(rank, ".") do
            local n = tonumber(c)
            if n then
                assert(n >= 1 and n <= 8 and not previousWasDigit, "Invalid FEN empty-square run")
                file = file + n
                previousWasDigit = true
            else
                assert(string.find("pnbrqkPNBRQK", c, 1, true), "Invalid FEN piece")
                assert(file < 8, "Invalid FEN rank")
                assert(not ((c == "P" or c == "p") and (row == 0 or row == 7)),
                    "Pawns cannot occupy the first or eighth rank")
                b[row*16+file] = c
                file = file + 1
                previousWasDigit = false
            end
            assert(file <= 8, "Invalid FEN rank")
        end
        assert(file == 8, "Invalid FEN rank")
        row = row + 1
    end
    assert(row == 8, "FEN must contain eight ranks")
    for i=0,127 do if on(i) and not b[i] then b[i] = "." end end
    local wk, bk, whiteKingSquare, blackKingSquare = 0, 0, nil, nil
    for i=0,127 do
        if on(i) then
            if b[i]=="K" then wk=wk+1; whiteKingSquare=i
            elseif b[i]=="k" then bk=bk+1; blackKingSquare=i end
        end
    end
    assert(wk == 1 and bk == 1, "FEN must contain exactly one king per side")
    local fileDistance=math.abs((whiteKingSquare%16)-(blackKingSquare%16))
    local rankDistance=math.abs(math.floor(whiteKingSquare/16)-math.floor(blackKingSquare/16))
    assert(math.max(fileDistance,rankDistance)>1, "Kings cannot occupy adjacent squares")
    local rights = 0
    if castling ~= "-" then
        if string.find(castling,"K",1,true) then rights=rights+1 end
        if string.find(castling,"Q",1,true) then rights=rights+2 end
        if string.find(castling,"k",1,true) then rights=rights+4 end
        if string.find(castling,"q",1,true) then rights=rights+8 end
    end
    assert(tonumber(full) >= 1, "FEN fullmove number must be at least one")
    if bit32.band(rights,1)~=0 then assert(b[116]=="K" and b[119]=="R", "Invalid white kingside castling right") end
    if bit32.band(rights,2)~=0 then assert(b[116]=="K" and b[112]=="R", "Invalid white queenside castling right") end
    if bit32.band(rights,4)~=0 then assert(b[4]=="k" and b[7]=="r", "Invalid black kingside castling right") end
    if bit32.band(rights,8)~=0 then assert(b[4]=="k" and b[0]=="r", "Invalid black queenside castling right") end
    local epSquare = ep ~= "-" and sqIndex(ep) or -1
    if epSquare >= 0 then
        assert((turn == "w" and ep:sub(2,2) == "6")
            or (turn == "b" and ep:sub(2,2) == "3"), "FEN en-passant rank does not match active color")
        assert(b[epSquare] == ".", "FEN en-passant target must be empty")
        local capturedSquare = epSquare + (turn == "w" and 16 or -16)
        local expectedPawn = turn == "w" and "p" or "P"
        assert(on(capturedSquare) and b[capturedSquare] == expectedPawn,
            "FEN en-passant target has no double-moved pawn behind it")
        local originSquare = epSquare + (turn == "w" and -16 or 16)
        assert(on(originSquare) and b[originSquare] == ".",
            "FEN en-passant origin square must be empty")
    end
    local state = {b=b, side=turn=="w" and 1 or -1, castle=rights,
        ep=epSquare, half=halfNumber, full=fullNumber, ply=0}
    -- The player who just moved may not have left their own king attacked.
    -- The side to move is allowed to be in check.
    if attacked then
        local previousSide=-state.side
        local previousKing=previousSide==1 and whiteKingSquare or blackKingSquare
        assert(not attacked(state,previousKing,state.side),
            "FEN leaves the side-not-to-move king in check")
    end
    state.hash1,state.hash2=computeZobrist(state)
    if NNUEModel.BuildAccumulator then state.nnueAcc=NNUEModel.BuildAccumulator(state) end
    return state
end

local function kingSquare(s, side)
    local wanted = side == 1 and "K" or "k"
    for i=0,127 do if on(i) and s.b[i] == wanted then return i end end
    return nil
end

attacked = function(s, target, bySide)
    local b = s.b
    -- Pawn attacks point diagonally toward the opposing side.
    local pawn = bySide == 1 and "P" or "p"
    local sourceRank = target + 16*bySide
    if on(sourceRank-1) and b[sourceRank-1] == pawn then return true end
    if on(sourceRank+1) and b[sourceRank+1] == pawn then return true end
    local knight = bySide == 1 and "N" or "n"
    for _,d in ipairs(KNIGHT) do local q=target+d; if on(q) and b[q]==knight then return true end end
    local king = bySide == 1 and "K" or "k"
    for _,d in ipairs(KING) do local q=target+d; if on(q) and b[q]==king then return true end end
    for _,d in ipairs(BISHOP) do
        local q=target+d
        while on(q) do
            local p=b[q]
            if p~="." then if color(p)==bySide and (lower(p)=="b" or lower(p)=="q") then return true end; break end
            q=q+d
        end
    end
    for _,d in ipairs(ROOK) do
        local q=target+d
        while on(q) do
            local p=b[q]
            if p~="." then if color(p)==bySide and (lower(p)=="r" or lower(p)=="q") then return true end; break end
            q=q+d
        end
    end
    return false
end
local function inCheck(s, side)
    local k=kingSquare(s,side)
    return k and attacked(s,k,-side) or false
end

local function apply(s,m,skipNNUE)
    local n=cloneState(s)
    local b=n.b
    local p=b[m.from]
    local captured=b[m.to]
    b[m.from]="."
    b[m.to]=m.promo and (s.side==1 and string.upper(m.promo) or m.promo) or p
    if m.ep then b[m.to+16*s.side]="." end
    if m.castle then
        if m.to>m.from then
            b[m.from+1]=b[m.from+3]; b[m.from+3]="."
        else
            b[m.from-1]=b[m.from-4]; b[m.from-4]="."
        end
    end
    if p=="K" then n.castle=n.castle-bit32.band(n.castle,3) end
    if p=="k" then n.castle=n.castle-bit32.band(n.castle,12) end
    if lower(p)=="r" and ROOK_RIGHTS[m.from] then n.castle=n.castle-bit32.band(n.castle,ROOK_RIGHTS[m.from]) end
    if lower(captured)=="r" and ROOK_RIGHTS[m.to] then n.castle=n.castle-bit32.band(n.castle,ROOK_RIGHTS[m.to]) end
    n.ep=-1
    if lower(p)=="p" and math.abs(m.to-m.from)==32 then n.ep=math.floor((m.to+m.from)/2) end
    n.half=(lower(p)=="p" or captured~="." or m.ep) and 0 or s.half+1
    if s.side==-1 then n.full=s.full+1 end
    n.side=-s.side
    n.ply=s.ply+1

    local h1,h2=s.hash1,s.hash2
    local function xorKey(key)
        h1=bit32.bxor(h1,key.a); h2=bit32.bxor(h2,key.b)
    end
    xorKey(ZOBRIST.Piece[p][m.from])
    if captured~="." then xorKey(ZOBRIST.Piece[captured][m.to]) end
    if m.ep then
        local capturedSquare=m.to+16*s.side
        xorKey(ZOBRIST.Piece[b[capturedSquare] == "." and (s.side==1 and "p" or "P") or b[capturedSquare]][capturedSquare])
    end
    if m.castle then
        local rookFrom=m.to>m.from and (m.from+3) or (m.from-4)
        local rookTo=m.to>m.from and (m.from+1) or (m.from-1)
        local rookPiece=s.side==1 and "R" or "r"
        xorKey(ZOBRIST.Piece[rookPiece][rookTo])
        xorKey(ZOBRIST.Piece[rookPiece][rookFrom])
    end
    xorKey(ZOBRIST.Piece[b[m.to]][m.to])
    xorKey(ZOBRIST.Castle[s.castle])
    xorKey(ZOBRIST.Castle[n.castle])
    if s.ep>=0 then xorKey(ZOBRIST.EnPassant[s.ep]) end
    if n.ep>=0 then xorKey(ZOBRIST.EnPassant[n.ep]) end
    xorKey(ZOBRIST.Side)
    n.hash1,n.hash2=h1,h2
    if not skipNNUE and NNUEModel.UpdateAccumulator then
        n.nnueAcc=NNUEModel.UpdateAccumulator(s,n,m)
    end
    return n
end

local function pseudoMoves(s, capturesOnly)
    local out,b={},s.b
    local function add(f,t,promo,ep,castle)
        if color(b[t]) == s.side then return end
        if lower(b[t]) == "k" then return end
        if capturesOnly and b[t]=="." and not ep and not promo then return end
        if promo then
            for _,q in ipairs({"q","r","b","n"}) do out[#out+1]={from=f,to=t,promo=q,ep=ep,castle=castle} end
        else out[#out+1]={from=f,to=t,ep=ep,castle=castle} end
    end
    for f=0,127 do
        if on(f) and color(b[f])==s.side then
            local p=lower(b[f])
            if p=="p" then
                local step=-16*s.side
                local t=f+step
                if on(t) and b[t]=="." and not capturesOnly then
                    add(f,t,(t<8 or t>=112) and "q" or nil)
                    local home=s.side==1 and 6 or 1
                    local t2=t+step
                    if math.floor(f/16)==home and b[t2]=="." then add(f,t2) end
                end
                for _,df in ipairs(PAWN_CAPTURE) do
                    local q=t+df
                    if on(q) and (color(b[q])==-s.side or q==s.ep) then
                        add(f,q,(q<8 or q>=112) and "q" or nil,q==s.ep)
                    end
                end
            else
                local dirs = p=="n" and KNIGHT or p=="b" and BISHOP or p=="r" and ROOK or p=="q" and QUEEN or KING
                for _,d in ipairs(dirs) do
                    local t=f+d
                    while on(t) do
                        if color(b[t])==s.side then break end
                        add(f,t)
                        if b[t]~="." or p=="n" or p=="k" then break end
                        t=t+d
                    end
                end
                if p=="k" and not capturesOnly and not inCheck(s,s.side) then
                    local home=s.side==1 and 116 or 4
                    local rook=s.side==1 and "R" or "r"
                    local kbit=s.side==1 and 1 or 4
                    local qbit=s.side==1 and 2 or 8
                    if f==home and bit32.band(s.castle,kbit)~=0 and b[f+3]==rook and b[f+1]=="." and b[f+2]=="." and not attacked(s,f+1,-s.side) and not attacked(s,f+2,-s.side) then add(f,f+2,nil,nil,true) end
                    if f==home and bit32.band(s.castle,qbit)~=0 and b[f-4]==rook and b[f-1]=="." and b[f-2]=="." and b[f-3]=="." and not attacked(s,f-1,-s.side) and not attacked(s,f-2,-s.side) then add(f,f-2,nil,nil,true) end
                end
            end
        end
    end
    return out
end
local function legalMoves(s, capturesOnly)
    local out={}
    for _,m in ipairs(pseudoMoves(s,capturesOnly)) do
        local n=apply(s,m,true)
        if not inCheck(n,s.side) then out[#out+1]=m end
    end
    return out
end

-- Early-exit legal-move probe used by quiescence to recognize stalemate
-- without building and sorting a complete move list.
local function hasLegalMove(s)
    for _,m in ipairs(pseudoMoves(s,false)) do
        local n=apply(s,m,true)
        if not inCheck(n,s.side) then return true end
    end
    return false
end

local function uci(m)
    return sqName(m.from)..sqName(m.to)..(m.promo or "")
end

-- Tactical ordering is essential: the previous source called moveOrder() in
-- every search sort but never defined it, which made RoBot fail at runtime.
local function moveOrder(s, m, ttMove, killers, history, ply, counterMoves, previousMove)
    local text = uci(m)
    if ttMove and text == ttMove then return 1000000000 end

    local moving = s.b[m.from]
    local captured = s.b[m.to]
    local movingKind = lower(moving)
    local capturedKind = captured ~= "." and lower(captured) or nil
    if m.ep then capturedKind = "p" end

    local score = 0
    if capturedKind then
        score = score + 500000 + (VALUE[capturedKind] or 0) * 16
            - (VALUE[movingKind] or 0)
    end
    if m.promo then
        score = score + 420000 + (VALUE[m.promo] or 0) - VALUE.p
    end

    if not capturedKind and not m.promo then
        local movingValue = VALUE[movingKind] or 0
        -- Most quiet destinations are not currently attacked. Avoid cloning the
        -- board and running two full attack scans unless the destination is already
        -- under enemy pressure; this preserves hanging-piece ordering at a fraction
        -- of the cost in the common case.
        if movingValue >= 300 and attacked(s, m.to, -s.side) then
            local child = apply(s, m)
            if attacked(child, m.to, child.side) and not attacked(child, m.to, s.side) then
                score = score + 240000
            end
        end
        local killerPair = killers[ply]
        if killerPair and killerPair[1] == text then
            score = score + 300000
        elseif killerPair and killerPair[2] == text then
            score = score + 280000
        end
        if previousMove and counterMoves then
            local priorKey = tostring(-s.side)..":"..tostring(previousMove.from)
                ..":"..tostring(previousMove.to)..":"..tostring(previousMove.promo or "")
            if counterMoves[priorKey] == text then score = score + 260000 end
        end
        local historyKey = tostring(s.side)..":"..tostring(m.from)..":"..tostring(m.to)
        score = score + (history[historyKey] or 0)
    end

    return score
end

local function sortSearchMoves(s, moves, ttMove, killers, history, ply, counterMoves, previousMove)
    for index=1,#moves do
        local move=moves[index]
        move._orderScore=moveOrder(s,move,ttMove,killers,history,ply,counterMoves,previousMove)
        move._orderUci=uci(move)
    end
    table.sort(moves,function(a,b)
        if a._orderScore==b._orderScore then return a._orderUci<b._orderUci end
        return a._orderScore>b._orderScore
    end)
    for index=1,#moves do
        moves[index]._orderScore=nil
        moves[index]._orderUci=nil
    end
    return moves
end

local function fenKey(s)
    local a={}
    for r=0,7 do
        local empty=0
        for f=0,7 do
            local p=s.b[r*16+f]
            if p=="." then empty=empty+1 else
                if empty>0 then a[#a+1]=tostring(empty); empty=0 end
                a[#a+1]=p
            end
        end
        if empty>0 then a[#a+1]=tostring(empty) end
        if r<7 then a[#a+1]="/" end
    end
    return table.concat(a)..(s.side==1 and " w " or " b ")..tostring(s.castle).." "..tostring(s.ep).." "..tostring(s.half)
end

-- Bundled compact NNUE-style network.
-- Architecture: 768 sparse piece-square features -> 32 clipped ReLU units -> 1 WDL-agnostic score.
-- First-layer accumulators are maintained incrementally in apply(); quantized scales are 64.
-- Training: 23,789 legal random-play positions distilled from the previous classical evaluator.
-- Held-out proxy-fit metrics: MAE 57.64 cp, RMSE 100.77 cp. This is a prototype evaluator,
-- not a Stockfish net and not evidence of stronger chess play.
NNUEModel.Version = "Move-Assist-Distilled-NNUE-0.1"
NNUEModel.FeatureCount = 768
NNUEModel.HiddenSize = 32
NNUEModel.Scale = 64
NNUEModel.OutputBias = 2
NNUEModel.TrainingSamples = 23789
NNUEModel.ValidationMAE = 57.64
NNUEModel.ValidationRMSE = 100.77
NNUEModel.TrainingTarget = "previous classical RoBot evaluation; white-centric centipawns"
NNUEModel.PieceFeature = {P=0,N=1,B=2,R=3,Q=4,K=5,p=6,n=7,b=8,r=9,q=10,k=11}
NNUEModel.HiddenBias = {
        91, 81, 81, 82, 89, 91, 88, 83, 83, 77, 89, 85, 88, 83, 81, 83, 83, 84, 80, 89, 82, 90, 82, 84,
        90, 80, 91, 88, 81, 84, 81, 90
}
NNUEModel.OutputWeights = {
        398, -415, -394, -386, 411, 423, 426, -395, -401, -416, 428, 397, 399, -396, -417, -399, -400, -389, -415, 413, -390, 429, -386, -388,
        397, -405, 419, 420, -405, -381, -399, 420
}
NNUEModel.InputWeights = {
        5, 3, -1, -4, -5, -4, -4, 0, -1, 5, 1, 5, -3, 5, 0, 3, 0, -5, -5, -1, 4, 1, 3, -1, 3, 2, 3, -2, 1, 1, -1, 0,
        -3, 4, 3, 3, 4, 4, -1, -2, 5, -3, -5, 5, 1, -5, 2, 0, 0, 4, -1, -5, -5, 2, -4, -3, -1, 2, 0, 2, 0, -5, -5, 3,
        1, 2, -5, 1, -2, -3, 0, 3, -2, -4, 2, 2, 1, -2, -5, 3, -3, 3, 2, 3, -4, 1, 3, -3, 4, 4, 0, 0, -1, -5, -3, 1,
        -2, 1, 2, 2, -2, 1, 5, -5, 5, -1, 2, -4, 0, -4, -2, -2, -2, 1, -5, -4, 3, 1, 4, 5, 3, 1, 5, 0, 5, 2, 2, -4,
        4, 0, -2, 3, -1, 0, -3, 1, 2, -1, -3, -4, 3, 3, -1, -1, -3, 0, -4, 4, 1, 5, 5, 5, -1, -3, -2, 3, -5, -4, -2, 3,
        -5, 0, -5, 3, -4, -4, 0, 0, 1, -5, 2, 3, 3, 4, -4, 3, 0, 1, -3, -3, -3, 5, -4, 5, -5, 1, 0, -3, 5, -5, 4, 3,
        -4, 5, -4, 3, -4, 3, -1, -5, 4, -6, -3, -2, 1, -3, 4, -3, -3, -5, 2, 2, 5, -2, -1, 3, -2, 5, -1, -5, 2, 0, -1, 1,
        -2, -3, 5, -3, 3, -4, 1, -5, 2, 3, -5, 5, 4, 2, -4, -5, 0, 4, 5, -4, -3, -4, -5, -1, -1, 2, 4, -5, -4, 2, -2, -4,
        137, -127, -132, -136, 132, 129, 130, -135, -136, -126, 125, 135, 141, -132, -127, -128, -132, -134, -124, 133, -140, 123, -143, -139, 142, -129, 123, 130, -127, -140, -134, 130,
        83, -59, -54, -63, 88, 90, 93, -52, -61, -69, 89, 82, 91, -59, -58, -58, -70, -56, -70, 91, -56, 93, -56, -54, 77, -64, 82, 86, -61, -56, -59, 88,
        167, -121, -125, -140, 154, 156, 158, -135, -132, -118, 158, 162, 160, -126, -125, -129, -132, -137, -119, 161, -132, 155, -135, -131, 174, -129, 162, 150, -124, -132, -135, 159,
        120, -76, -79, -85, 74, 63, 63, -78, -76, -71, 66, 126, 108, -84, -69, -78, -79, -88, -73, 72, -85, 64, -90, -90, 121, -77, 67, 66, -73, -92, -77, 67,
        150, -52, -72, -92, 149, 108, 112, -67, -58, -47, 113, 155, 147, -73, -38, -66, -66, -78, -51, 117, -79, 99, -79, -69, 161, -62, 118, 125, -49, -91, -58, 109,
        104, -39, -47, -44, 91, 78, 80, -52, -43, -49, 82, 106, 102, -52, -41, -42, -49, -53, -47, 84, -49, 79, -53, -42, 103, -49, 88, 89, -48, -46, -56, 89,
        57, -43, -55, -47, 73, 40, 46, -54, -60, -43, 46, 67, 57, -50, -33, -53, -49, -51, -56, 43, -58, 42, -51, -48, 81, -52, 49, 55, -35, -57, -50, 45,
        50, -42, -40, -33, 54, 65, 72, -38, -39, -38, 59, 50, 51, -42, -45, -44, -34, -45, -40, 68, -38, 64, -40, -36, 57, -28, 63, 58, -46, -41, -37, 61,
        59, -11, -6, -5, 59, 59, 64, -7, -13, -8, 64, 58, 68, -11, -9, -10, -5, -11, -8, 64, -7, 66, -10, -6, 64, -6, 58, 63, -10, -9, -4, 60,
        66, -26, -38, -38, 52, 71, 69, -27, -34, -20, 75, 59, 45, -30, -26, -29, -33, -34, -25, 61, -28, 68, -36, -32, 69, -22, 70, 71, -29, -34, -29, 78,
        72, -37, -43, -45, 65, 81, 80, -40, -33, -39, 79, 58, 54, -41, -31, -40, -45, -50, -34, 71, -46, 77, -44, -45, 69, -39, 74, 71, -36, -49, -38, 75,
        46, -59, -52, -57, 69, 48, 57, -58, -52, -55, 55, 39, 64, -60, -54, -53, -55, -57, -55, 55, -53, 55, -67, -54, 67, -57, 53, 57, -51, -53, -58, 46,
        87, -29, -34, -38, 101, 79, 71, -34, -33, -27, 71, 90, 102, -31, -30, -34, -31, -41, -28, 82, -38, 66, -34, -30, 110, -39, 75, 79, -34, -45, -32, 73,
        58, -42, -34, -34, 60, 64, 67, -38, -33, -41, 65, 37, 41, -41, -42, -35, -40, -34, -42, 57, -34, 63, -34, -37, 51, -34, 56, 59, -35, -39, -40, 65,
        37, -40, -40, -42, 41, 54, 59, -45, -44, -42, 53, 31, 30, -46, -43, -44, -47, -47, -47, 52, -35, 56, -43, -48, 31, -39, 52, 47, -45, -43, -31, 53,
        64, 2, 1, -5, 54, 57, 58, -3, 1, 1, 54, 64, 61, -7, -2, -1, -4, -1, -2, 61, -4, 60, -3, -5, 64, 1, 62, 62, -5, 2, -2, 57,
        59, -18, -11, -16, 63, 63, 68, -15, -12, -19, 62, 56, 54, -12, -18, -12, -17, -13, -15, 61, -13, 65, -12, -15, 59, -14, 60, 63, -16, -15, -11, 67,
        90, -9, -13, -20, 82, 89, 72, -11, -12, -8, 86, 74, 75, -13, -13, -18, -15, -15, -12, 79, -16, 75, -11, -16, 82, -10, 86, 78, -13, -15, -8, 82,
        52, -24, -27, -22, 72, 65, 66, -25, -23, -19, 72, 54, 51, -24, -24, -22, -20, -22, -23, 63, -23, 68, -22, -25, 74, -26, 67, 66, -17, -23, -16, 65,
        57, -28, -23, -26, 69, 69, 67, -29, -25, -27, 72, 68, 68, -30, -30, -26, -28, -30, -31, 60, -29, 71, -29, -29, 57, -26, 68, 65, -27, -29, -32, 66,
        79, -5, -13, -16, 91, 77, 80, -12, -9, -9, 80, 74, 68, -11, -7, -8, -9, -17, -6, 81, -10, 80, -11, -10, 85, -9, 79, 83, -8, -15, -12, 83,
        88, -12, -9, -15, 80, 75, 77, -8, -13, -13, 71, 85, 86, -6, -12, -10, -8, -13, -14, 76, -8, 74, -10, -9, 74, -10, 71, 69, -13, -14, -7, 76,
        66, -10, -14, -20, 58, 52, 58, -11, -18, -2, 56, 60, 54, -10, -9, -12, -13, -17, -8, 61, -12, 55, -26, -15, 66, -9, 57, 57, -9, -12, -11, 59,
        73, -1, -8, 0, 76, 79, 69, -3, 4, -1, 82, 68, 70, -1, -1, 0, 0, -2, 5, 72, -6, 70, 2, -1, 75, -6, 84, 77, -2, 0, -4, 72,
        45, -25, -24, -23, 45, 53, 56, -21, -19, -28, 55, 42, 27, -22, -19, -23, -22, -20, -24, 51, -24, 54, -22, -18, 49, -25, 52, 49, -21, -19, -28, 54,
        63, -15, -15, -17, 70, 58, 58, -18, -17, -16, 66, 72, 74, -18, -17, -15, -19, -18, -16, 60, -16, 58, -15, -18, 67, -20, 62, 59, -13, -23, -18, 57,
        71, -19, -15, -14, 61, 57, 60, -16, -12, -15, 62, 69, 61, -21, -13, -17, -20, -15, -15, 64, -21, 61, -20, -17, 71, -21, 60, 60, -16, -18, -19, 64,
        68, -26, -28, -27, 72, 74, 74, -23, -22, -24, 73, 54, 61, -29, -21, -26, -29, -29, -23, 71, -28, 77, -26, -26, 64, -26, 70, 68, -25, -26, -32, 74,
        65, -25, -25, -20, 75, 62, 55, -22, -23, -21, 56, 73, 65, -26, -20, -22, -23, -24, -26, 63, -25, 61, -19, -23, 69, -26, 66, 67, -20, -25, -27, 63,
        45, -26, -23, -32, 38, 57, 51, -28, -29, -27, 49, 44, 49, -25, -25, -26, -22, -26, -29, 47, -26, 49, -30, -26, 46, -32, 58, 56, -26, -27, -27, 50,
        83, 2, -3, -10, 81, 76, 77, -2, -3, 0, 77, 87, 96, -2, -4, 0, -6, -4, -1, 79, -3, 74, -2, -7, 88, 3, 80, 82, -2, 1, -2, 82,
        40, -20, -24, -16, 53, 53, 53, -18, -18, -20, 51, 43, 46, -21, -19, -21, -17, -17, -16, 46, -23, 51, -20, -17, 48, -19, 51, 49, -21, -18, -19, 49,
        63, -17, -22, -25, 58, 50, 55, -22, -24, -18, 54, 60, 52, -20, -21, -21, -21, -23, -25, 63, -22, 58, -23, -24, 67, -21, 52, 58, -20, -25, -20, 57,
        80, -1, -8, -6, 77, 72, 71, -7, -4, -7, 71, 75, 79, -9, -3, -7, -11, -8, -2, 75, -4, 72, -14, -11, 71, -7, 71, 75, -5, -11, -10, 67,
        69, -8, -13, -16, 70, 59, 60, -17, -12, -7, 68, 56, 58, -12, -12, -13, -14, -15, -12, 59, -12, 65, -10, -14, 65, -9, 65, 62, -14, -14, -15, 66,
        77, -10, -13, -14, 72, 67, 66, -14, -14, -9, 64, 86, 76, -11, -10, -9, -12, -12, -13, 79, -16, 72, -13, -14, 84, -11, 68, 68, -11, -14, -12, 71,
        58, -17, -21, -24, 51, 54, 49, -21, -21, -18, 52, 56, 58, -23, -17, -22, -23, -24, -23, 51, -21, 53, -22, -24, 53, -19, 53, 54, -17, -25, -25, 56,
        65, -10, -6, -9, 70, 76, 76, -11, -11, -7, 76, 70, 66, -11, -11, -10, -12, -8, -16, 74, -7, 77, -7, -8, 69, -12, 73, 70, -7, -3, -17, 70,
        84, -1, -2, -5, 89, 71, 61, -8, -4, -7, 64, 105, 105, -7, 0, -8, -3, -9, -4, 75, -3, 68, -7, -7, 78, -6, 73, 72, -5, -10, -4, 70,
        81, -3, -9, -11, 75, 76, 73, -9, -10, -5, 70, 71, 65, -6, -7, -11, -13, -6, -9, 75, -9, 67, -10, -12, 74, -9, 79, 77, -11, -11, -8, 70,
        67, -13, -16, -15, 69, 60, 55, -15, -13, -18, 59, 86, 92, -15, -16, -17, -15, -14, -14, 65, -11, 57, -18, -13, 72, -11, 57, 60, -18, -15, -13, 61,
        41, -37, -38, -39, 37, 41, 39, -38, -34, -36, 44, 34, 47, -39, -32, -38, -35, -41, -34, 35, -42, 41, -42, -40, 39, -39, 38, 42, -33, -42, -40, 37,
        83, -13, -11, -12, 83, 71, 74, -13, -15, -10, 71, 102, 98, -14, -12, -14, -12, -18, -13, 78, -17, 78, -12, -18, 80, -12, 77, 81, -13, -17, -20, 72,
        34, -30, -27, -15, 35, 46, 44, -20, -21, -27, 51, 41, 49, -20, -24, -23, -20, -20, -20, 44, -30, 49, -24, -21, 33, -28, 46, 47, -25, -18, -30, 48,
        38, -21, -26, -22, 48, 47, 41, -23, -25, -21, 47, 30, 37, -26, -24, -22, -21, -22, -22, 37, -21, 45, -24, -25, 33, -19, 47, 46, -20, -21, -26, 43,
        64, -39, -36, -38, 51, 48, 47, -36, -37, -34, 44, 73, 63, -36, -34, -38, -38, -36, -35, 50, -38, 48, -45, -34, 53, -42, 49, 51, -32, -35, -38, 48,
        54, -29, -31, -32, 42, 50, 52, -29, -38, -27, 47, 48, 52, -30, -31, -27, -33, -34, -32, 48, -33, 54, -34, -33, 52, -29, 50, 49, -30, -36, -27, 55,
        58, -11, -13, -10, 58, 62, 63, -15, -14, -13, 62, 63, 59, -13, -18, -14, -16, -12, -17, 60, -8, 63, -13, -17, 55, -14, 64, 62, -15, -12, -8, 59,
        0, 2, 0, -5, -4, 3, -5, -1, 1, 1, 1, -4, 3, 5, 1, 3, -5, 2, 5, 2, 2, 0, 4, 0, 0, 4, -2, 5, -1, 1, 2, -3,
        1, -4, 5, 4, -3, 5, -2, -4, -2, -1, -5, 5, -3, 5, 0, 4, -4, -4, 1, 3, 2, -3, 4, 0, -2, 4, -1, 3, -5, 4, -5, -2,
        1, 5, -5, 5, 2, -5, 1, 4, 5, -2, -1, 5, 2, -4, 4, -1, 1, 2, -2, 0, 2, 1, -5, -3, -5, 4, 1, 2, 2, -3, 1, 3,
        -5, -4, 0, -4, -5, 5, 5, 6, 4, 2, 1, -4, 4, 2, -2, 0, -5, -4, 3, -5, -3, 4, -3, 0, -6, 0, -5, -1, -3, -2, -3, 1,
        1, -1, -1, 5, 0, 2, 4, -5, 3, -1, -2, 2, 2, -4, 0, -1, 0, -2, 4, -1, -2, 2, 4, 5, 5, 4, -1, -4, 2, -1, -4, -1,
        0, 4, 5, 3, -3, -4, -2, 3, 2, 3, 1, -4, -4, 0, 0, 5, 3, 2, 0, -3, -1, -2, -1, 4, 5, 5, 3, 1, 5, -2, 2, -5,
        -5, -2, 2, -2, -3, 3, 4, -4, 4, -1, -4, 5, 4, 1, 2, 0, 1, -3, 5, 2, -5, -5, 3, -3, -2, 0, 2, 0, -2, 1, 4, -4,
        0, 0, 4, 0, -1, -5, -3, -3, -3, 5, 1, -5, 2, -1, 3, -5, -2, 5, 5, 3, 4, 2, 2, 3, 3, 3, 5, 0, -3, -5, 3, 5,
        81, -79, -76, -82, 82, 83, 87, -87, -82, -82, 67, 78, 81, -85, -75, -86, -83, -87, -76, 75, -80, 68, -85, -80, 48, -76, 71, 69, -82, -85, -89, 80,
        102, -86, -78, -91, 101, 107, 105, -91, -89, -87, 106, 105, 100, -96, -84, -91, -102, -90, -92, 108, -87, 103, -82, -95, 108, -93, 108, 108, -92, -93, -89, 105,
        161, -68, -66, -67, 165, 151, 153, -68, -66, -71, 144, 166, 179, -69, -67, -69, -68, -78, -62, 156, -70, 158, -67, -67, 170, -67, 151, 150, -69, -70, -69, 150,
        107, -105, -108, -112, 100, 103, 111, -112, -105, -105, 103, 99, 101, -105, -110, -108, -113, -110, -108, 115, -109, 106, -110, -112, 109, -107, 103, 104, -108, -112, -113, 109,
        95, -81, -94, -78, 97, 94, 96, -94, -90, -84, 90, 101, 102, -95, -88, -88, -89, -106, -87, 99, -96, 88, -101, -91, 99, -92, 97, 95, -96, -106, -89, 95,
        79, -80, -67, -78, 76, 86, 89, -77, -67, -69, 74, 77, 75, -82, -72, -72, -77, -76, -72, 80, -72, 86, -86, -76, 82, -77, 82, 80, -77, -78, -83, 87,
        84, -119, -143, -155, 78, 49, 51, -129, -137, -101, 59, 91, 73, -138, -100, -124, -129, -152, -121, 64, -142, 53, -156, -140, 99, -118, 52, 71, -112, -148, -129, 61,
        109, -120, -134, -135, 108, 107, 107, -134, -130, -127, 105, 111, 109, -134, -123, -130, -137, -129, -121, 119, -132, 107, -132, -135, 115, -120, 115, 111, -125, -146, -127, 103,
        124, -106, -99, -104, 110, 102, 98, -109, -100, -101, 103, 112, 106, -93, -94, -106, -100, -124, -95, 107, -111, 102, -114, -111, 131, -108, 103, 109, -100, -108, -120, 106,
        93, -94, -97, -104, 87, 91, 99, -97, -105, -101, 89, 83, 69, -92, -101, -97, -100, -106, -93, 88, -99, 93, -99, -103, 99, -95, 94, 88, -101, -105, -103, 89,
        112, -118, -114, -118, 113, 114, 121, -129, -118, -114, 124, 106, 112, -118, -122, -120, -121, -123, -120, 123, -123, 121, -129, -122, 115, -124, 122, 116, -123, -126, -113, 120,
        125, -100, -97, -104, 119, 106, 110, -95, -104, -99, 110, 133, 132, -101, -100, -100, -100, -107, -94, 112, -105, 113, -110, -103, 129, -95, 110, 115, -104, -104, -104, 116,
        136, -88, -101, -102, 136, 137, 143, -96, -96, -96, 135, 137, 142, -98, -92, -97, -92, -99, -88, 140, -95, 134, -96, -99, 142, -85, 141, 127, -99, -103, -98, 136,
        205, -65, -78, -77, 177, 130, 107, -73, -70, -72, 116, 196, 247, -75, -69, -75, -77, -78, -67, 138, -77, 117, -84, -82, 170, -70, 141, 136, -78, -83, -81, 136,
        149, -111, -117, -126, 141, 135, 138, -111, -113, -104, 140, 148, 154, -112, -118, -115, -120, -118, -104, 133, -124, 133, -119, -129, 149, -113, 138, 129, -119, -131, -122, 133,
        89, -75, -67, -68, 101, 89, 93, -69, -62, -69, 97, 94, 97, -72, -70, -70, -71, -63, -72, 109, -72, 91, -68, -72, 89, -67, 90, 87, -72, -66, -60, 92,
        123, -91, -106, -110, 122, 114, 125, -97, -110, -100, 120, 130, 128, -102, -100, -106, -98, -103, -95, 120, -102, 115, -101, -103, 122, -101, 122, 121, -101, -103, -112, 131,
        110, -106, -96, -106, 116, 97, 88, -106, -98, -97, 86, 109, 105, -97, -97, -104, -90, -102, -94, 108, -99, 94, -104, -103, 111, -98, 109, 99, -95, -106, -93, 106,
        124, -96, -96, -101, 121, 120, 122, -90, -93, -95, 117, 130, 109, -83, -90, -97, -88, -100, -91, 124, -97, 122, -101, -89, 130, -83, 123, 119, -89, -98, -98, 116,
        128, -104, -109, -116, 142, 123, 127, -107, -109, -106, 124, 139, 135, -102, -101, -104, -110, -113, -98, 129, -116, 120, -114, -111, 136, -101, 122, 122, -105, -114, -106, 121,
        117, -94, -103, -102, 124, 113, 118, -105, -103, -97, 121, 117, 128, -100, -97, -104, -101, -106, -101, 112, -102, 115, -99, -101, 116, -99, 112, 119, -108, -101, -99, 118,
        105, -110, -123, -126, 100, 104, 106, -119, -115, -117, 109, 96, 90, -118, -110, -118, -120, -120, -112, 102, -127, 104, -125, -126, 102, -114, 103, 98, -114, -127, -117, 108,
        148, -83, -87, -97, 124, 112, 104, -96, -88, -86, 111, 205, 203, -95, -85, -91, -78, -92, -79, 131, -94, 109, -99, -97, 148, -80, 123, 122, -85, -108, -92, 108,
        146, -101, -111, -109, 132, 108, 110, -111, -107, -98, 101, 156, 214, -107, -108, -110, -108, -108, -94, 106, -112, 106, -105, -115, 122, -107, 104, 118, -103, -117, -105, 106,
        132, -73, -73, -77, 131, 103, 101, -72, -74, -77, 95, 193, 216, -70, -78, -80, -74, -78, -76, 123, -80, 102, -77, -80, 127, -78, 103, 113, -79, -79, -70, 109,
        124, -85, -92, -93, 123, 117, 125, -87, -93, -86, 119, 114, 115, -84, -86, -85, -89, -92, -83, 121, -90, 122, -92, -85, 124, -87, 120, 120, -82, -92, -87, 113,
        113, -99, -101, -105, 112, 127, 102, -99, -99, -95, 109, 99, 108, -101, -96, -101, -102, -109, -94, 95, -100, 104, -105, -105, 103, -100, 123, 128, -100, -98, -106, 96,
        126, -103, -98, -110, 127, 119, 123, -105, -107, -103, 118, 131, 125, -101, -96, -102, -105, -108, -103, 124, -105, 126, -102, -105, 129, -101, 120, 126, -106, -108, -95, 127,
        134, -104, -100, -95, 127, 129, 124, -101, -100, -99, 130, 129, 127, -104, -92, -98, -96, -100, -93, 128, -102, 132, -107, -103, 135, -97, 126, 126, -99, -112, -100, 133,
        117, -115, -111, -117, 114, 116, 127, -114, -113, -114, 126, 119, 112, -114, -120, -116, -115, -119, -111, 126, -116, 119, -110, -115, 117, -111, 120, 120, -110, -122, -111, 121,
        126, -89, -103, -109, 120, 117, 117, -99, -97, -88, 112, 127, 137, -96, -97, -94, -96, -93, -91, 120, -96, 111, -89, -102, 121, -97, 118, 114, -89, -98, -87, 114,
        90, -69, -85, -79, 78, 77, 83, -78, -78, -73, 78, 81, 84, -84, -79, -72, -87, -88, -68, 76, -80, 71, -80, -82, 85, -71, 75, 76, -81, -82, -87, 77,
        95, -81, -93, -95, 92, 101, 102, -91, -91, -89, 99, 96, 98, -86, -87, -91, -92, -92, -83, 104, -91, 95, -92, -99, 93, -83, 104, 97, -86, -98, -96, 99,
        109, -102, -108, -104, 109, 105, 105, -106, -104, -98, 105, 111, 107, -104, -102, -108, -106, -105, -107, 106, -104, 108, -109, -106, 112, -105, 107, 103, -111, -108, -101, 110,
        114, -94, -93, -95, 117, 121, 120, -92, -94, -89, 115, 113, 113, -97, -95, -95, -96, -96, -92, 111, -97, 118, -93, -96, 120, -100, 119, 113, -97, -95, -98, 118,
        100, -102, -109, -108, 96, 104, 110, -106, -107, -102, 109, 97, 83, -106, -103, -110, -107, -113, -99, 100, -114, 103, -116, -109, 101, -103, 106, 103, -103, -112, -107, 106,
        118, -86, -97, -103, 115, 127, 126, -93, -97, -87, 129, 120, 106, -94, -91, -94, -95, -96, -88, 123, -100, 121, -96, -96, 117, -88, 119, 128, -93, -101, -86, 118,
        95, -97, -109, -116, 107, 102, 98, -113, -107, -100, 111, 98, 112, -107, -102, -107, -104, -114, -103, 102, -111, 100, -112, -112, 104, -103, 104, 113, -100, -119, -101, 108,
        86, -93, -98, -112, 81, 83, 80, -101, -96, -97, 83, 88, 83, -101, -78, -108, -97, -105, -90, 86, -102, 77, -121, -113, 84, -94, 78, 76, -90, -129, -91, 82,
        95, -91, -101, -94, 96, 84, 87, -94, -96, -94, 91, 97, 81, -97, -83, -91, -95, -96, -93, 80, -102, 84, -100, -93, 98, -89, 83, 87, -89, -105, -92, 83,
        113, -73, -80, -77, 111, 104, 110, -73, -79, -74, 106, 105, 95, -75, -78, -75, -83, -82, -75, 108, -82, 107, -82, -83, 119, -78, 105, 109, -79, -79, -80, 105,
        127, -92, -86, -88, 125, 124, 130, -86, -89, -87, 129, 130, 128, -85, -81, -88, -80, -89, -82, 126, -88, 126, -88, -85, 127, -83, 128, 124, -88, -89, -81, 129,
        126, -81, -88, -93, 150, 121, 117, -86, -85, -86, 127, 131, 147, -85, -82, -85, -88, -85, -80, 124, -86, 119, -95, -91, 138, -85, 130, 131, -85, -91, -88, 117,
        131, -78, -75, -68, 123, 125, 125, -77, -73, -79, 119, 125, 127, -76, -74, -74, -75, -64, -76, 128, -79, 121, -66, -75, 126, -85, 125, 125, -80, -69, -82, 128,
        129, -94, -93, -97, 127, 133, 135, -91, -89, -89, 133, 125, 114, -91, -90, -90, -91, -93, -94, 129, -95, 131, -91, -97, 129, -91, 133, 133, -92, -92, -88, 131,
        97, -102, -112, -115, 87, 86, 88, -109, -110, -102, 88, 109, 99, -107, -100, -111, -105, -110, -103, 90, -115, 86, -122, -111, 95, -102, 90, 91, -106, -120, -105, 87,
        148, -69, -72, -78, 112, 121, 113, -70, -66, -74, 126, 161, 151, -78, -69, -74, -70, -78, -68, 116, -70, 120, -76, -75, 151, -70, 116, 117, -66, -78, -71, 119,
        118, -77, -71, -81, 117, 112, 110, -77, -77, -75, 110, 125, 125, -74, -73, -77, -79, -73, -78, 113, -78, 108, -74, -73, 116, -75, 110, 112, -71, -77, -77, 115,
        91, -64, -61, -67, 100, 102, 102, -68, -67, -67, 93, 95, 91, -60, -67, -66, -73, -70, -64, 99, -70, 104, -65, -67, 99, -68, 89, 92, -62, -69, -67, 94,
        100, -97, -96, -93, 98, 104, 102, -101, -94, -93, 103, 98, 100, -98, -97, -100, -92, -101, -97, 99, -93, 103, -99, -101, 103, -97, 101, 99, -96, -100, -92, 103,
        95, -101, -106, -102, 104, 98, 99, -100, -101, -97, 102, 92, 89, -103, -98, -96, -99, -98, -105, 99, -100, 100, -102, -98, 96, -107, 94, 97, -98, -94, -95, 96,
        121, -95, -94, -92, 114, 114, 118, -92, -95, -98, 115, 125, 118, -95, -98, -90, -95, -94, -93, 115, -96, 118, -90, -94, 118, -91, 119, 116, -92, -95, -92, 115,
        155, -76, -77, -81, 131, 122, 118, -78, -80, -76, 115, 168, 161, -75, -76, -77, -78, -79, -72, 135, -82, 121, -84, -82, 163, -74, 128, 124, -78, -79, -78, 129,
        113, -90, -91, -93, 119, 118, 118, -89, -85, -89, 118, 117, 116, -90, -90, -90, -93, -86, -89, 119, -85, 115, -84, -91, 114, -93, 112, 113, -86, -89, -92, 116,
        112, -78, -80, -82, 105, 108, 102, -74, -76, -68, 103, 106, 100, -80, -69, -77, -69, -77, -77, 109, -81, 104, -84, -84, 114, -80, 108, 108, -80, -85, -79, 114,
        121, -75, -76, -77, 99, 111, 108, -71, -64, -70, 110, 114, 103, -73, -67, -69, -71, -72, -68, 112, -71, 108, -62, -76, 118, -71, 110, 105, -70, -76, -69, 114,
        123, -90, -89, -88, 128, 124, 128, -86, -79, -85, 133, 129, 128, -89, -81, -89, -83, -93, -87, 123, -90, 129, -90, -90, 126, -86, 125, 124, -83, -89, -89, 123,
        104, -83, -85, -84, 105, 103, 105, -74, -83, -84, 101, 105, 86, -75, -75, -79, -80, -77, -74, 104, -83, 102, -75, -81, 108, -82, 102, 103, -74, -76, -81, 104,
        112, -78, -71, -65, 108, 115, 111, -77, -70, -77, 113, 111, 112, -77, -77, -78, -77, -74, -74, 114, -73, 118, -72, -75, 114, -76, 118, 117, -76, -67, -77, 114,
        103, -70, -72, -72, 105, 105, 107, -65, -73, -75, 99, 101, 111, -72, -72, -73, -65, -65, -66, 101, -66, 102, -66, -71, 106, -63, 101, 100, -67, -65, -66, 110,
        94, -63, -73, -64, 96, 95, 95, -72, -66, -62, 89, 96, 97, -66, -61, -72, -65, -70, -69, 98, -67, 97, -72, -72, 91, -63, 94, 92, -69, -65, -65, 94,
        112, -90, -86, -83, 130, 138, 130, -80, -76, -78, 135, 129, 136, -79, -82, -82, -85, -85, -85, 132, -87, 131, -92, -79, 120, -80, 133, 133, -76, -82, -82, 132,
        106, -72, -76, -79, 103, 110, 106, -73, -73, -76, 112, 94, 94, -74, -73, -77, -72, -74, -70, 111, -72, 107, -73, -74, 108, -71, 113, 108, -73, -76, -70, 112,
        87, -72, -81, -93, 98, 95, 88, -82, -75, -76, 88, 93, 88, -82, -72, -89, -74, -79, -69, 91, -81, 87, -78, -80, 85, -78, 89, 87, -76, -80, -80, 93,
        133, -131, -146, -139, 133, 131, 137, -141, -136, -138, 132, 133, 127, -142, -133, -135, -136, -143, -138, 135, -146, 134, -142, -142, 136, -140, 131, 137, -136, -141, -141, 130,
        118, -89, -88, -95, 106, 114, 112, -89, -83, -84, 112, 123, 116, -93, -80, -94, -96, -94, -89, 118, -91, 115, -96, -89, 130, -81, 118, 109, -88, -91, -94, 111,
        134, -106, -113, -116, 133, 124, 121, -114, -114, -114, 122, 133, 137, -112, -112, -117, -111, -114, -114, 133, -114, 124, -118, -117, 128, -113, 120, 125, -109, -121, -111, 126,
        94, -138, -141, -143, 85, 95, 103, -146, -141, -142, 97, 91, 85, -141, -145, -141, -142, -143, -147, 88, -149, 96, -148, -144, 94, -142, 95, 94, -141, -140, -138, 96,
        213, -127, -161, -196, 213, 199, 203, -157, -145, -130, 188, 211, 203, -141, -139, -137, -145, -144, -139, 198, -144, 177, -162, -164, 213, -139, 203, 202, -137, -164, -129, 200,
        141, -93, -105, -106, 131, 118, 121, -107, -99, -100, 127, 143, 131, -103, -95, -101, -104, -108, -94, 134, -107, 119, -106, -106, 146, -105, 116, 116, -105, -114, -104, 127,
        202, -115, -123, -125, 151, 153, 144, -127, -121, -110, 142, 205, 188, -127, -111, -121, -120, -126, -106, 159, -125, 146, -127, -126, 210, -112, 153, 153, -117, -127, -126, 148,
        151, -79, -83, -82, 150, 130, 137, -79, -74, -81, 143, 154, 160, -83, -80, -80, -73, -70, -81, 139, -77, 136, -80, -80, 148, -71, 132, 140, -74, -77, -76, 139,
        134, -100, -99, -101, 128, 136, 140, -95, -99, -94, 127, 127, 127, -99, -104, -102, -93, -96, -95, 130, -97, 128, -104, -92, 131, -99, 134, 134, -95, -96, -103, 131,
        114, -103, -113, -115, 113, 110, 114, -109, -112, -111, 110, 110, 100, -114, -100, -111, -116, -115, -100, 106, -111, 111, -119, -119, 118, -106, 106, 114, -115, -121, -111, 114,
        135, -79, -83, -82, 128, 133, 137, -84, -81, -85, 135, 143, 126, -80, -79, -84, -83, -82, -86, 137, -86, 134, -84, -80, 134, -80, 133, 128, -87, -84, -78, 132,
        59, -62, -59, -56, 59, 54, 66, -59, -63, -61, 63, 54, 42, -56, -63, -55, -62, -57, -51, 70, -57, 64, -60, -50, 48, -53, 64, 61, -56, -56, -62, 68,
        133, -108, -120, -117, 123, 118, 122, -113, -116, -109, 126, 129, 134, -118, -110, -113, -109, -119, -106, 120, -117, 119, -113, -116, 131, -113, 122, 114, -112, -118, -114, 122,
        109, -89, -95, -101, 110, 112, 120, -97, -101, -86, 115, 114, 117, -93, -90, -97, -97, -96, -91, 111, -97, 109, -100, -96, 116, -96, 114, 113, -97, -99, -89, 115,
        109, -91, -101, -102, 102, 107, 110, -96, -97, -90, 113, 95, 106, -94, -84, -89, -98, -95, -90, 110, -103, 107, -97, -92, 107, -93, 104, 107, -97, -101, -93, 112,
        103, -111, -122, -125, 90, 89, 97, -116, -127, -121, 89, 94, 84, -119, -108, -119, -114, -129, -107, 97, -119, 97, -162, -132, 103, -114, 97, 95, -120, -140, -116, 98,
        142, -98, -104, -102, 125, 113, 97, -103, -105, -94, 91, 144, 141, -102, -95, -99, -98, -100, -96, 120, -105, 96, -104, -106, 138, -101, 114, 109, -92, -104, -100, 111,
        104, -99, -107, -107, 102, 103, 105, -108, -100, -95, 96, 93, 100, -108, -103, -109, -107, -105, -106, 102, -112, 97, -105, -110, 106, -111, 106, 100, -104, -112, -108, 97,
        141, -114, -127, -133, 132, 132, 129, -129, -122, -123, 130, 135, 135, -128, -122, -120, -129, -129, -123, 131, -136, 131, -133, -127, 143, -122, 132, 133, -129, -129, -127, 136,
        108, -89, -97, -100, 110, 103, 116, -93, -98, -97, 113, 114, 113, -94, -95, -101, -100, -100, -97, 108, -99, 109, -100, -95, 111, -96, 113, 118, -103, -93, -93, 101,
        112, -113, -123, -123, 112, 108, 115, -126, -116, -111, 106, 118, 118, -121, -116, -118, -121, -125, -113, 115, -123, 115, -119, -122, 116, -115, 113, 111, -118, -126, -117, 106,
        135, -102, -115, -115, 122, 129, 133, -119, -109, -111, 133, 136, 138, -113, -102, -114, -117, -117, -110, 132, -115, 129, -114, -109, 136, -116, 130, 133, -107, -125, -115, 126,
        120, -107, -106, -105, 106, 110, 112, -105, -102, -98, 110, 107, 107, -106, -97, -100, -105, -108, -100, 112, -107, 112, -106, -109, 118, -110, 117, 116, -104, -105, -109, 112,
        141, -93, -98, -102, 133, 108, 115, -100, -98, -103, 115, 132, 125, -96, -91, -96, -94, -98, -86, 122, -98, 111, -104, -99, 126, -96, 111, 118, -97, -101, -93, 115,
        108, -90, -96, -92, 114, 111, 114, -92, -93, -89, 120, 102, 98, -92, -89, -95, -100, -92, -91, 113, -92, 114, -102, -95, 104, -94, 115, 113, -86, -95, -93, 112,
        135, -98, -106, -108, 132, 132, 138, -106, -101, -101, 127, 140, 134, -106, -95, -107, -97, -107, -102, 141, -103, 135, -105, -109, 138, -105, 128, 131, -95, -109, -99, 134,
        125, -92, -100, -99, 124, 121, 129, -98, -97, -102, 118, 122, 126, -100, -94, -99, -94, -96, -99, 118, -99, 118, -95, -101, 120, -100, 121, 123, -94, -102, -92, 124,
        128, -108, -118, -122, 117, 121, 122, -115, -114, -114, 123, 129, 127, -116, -112, -119, -118, -116, -112, 124, -118, 125, -116, -117, 132, -109, 129, 122, -114, -123, -114, 119,
        119, -96, -97, -93, 119, 121, 126, -98, -97, -102, 119, 114, 114, -99, -96, -97, -94, -99, -100, 121, -101, 123, -98, -98, 120, -100, 124, 127, -95, -105, -99, 125,
        106, -109, -119, -114, 108, 110, 116, -112, -106, -115, 113, 96, 105, -113, -109, -115, -117, -118, -112, 115, -115, 113, -112, -115, 110, -116, 119, 113, -115, -120, -116, 116,
        135, -90, -94, -91, 135, 143, 137, -94, -88, -87, 134, 154, 124, -94, -85, -90, -92, -95, -94, 135, -92, 129, -98, -92, 125, -96, 131, 127, -94, -93, -91, 132,
        152, -69, -79, -78, 142, 135, 127, -80, -81, -70, 131, 141, 147, -72, -77, -79, -73, -76, -73, 133, -80, 137, -76, -82, 144, -75, 131, 129, -73, -84, -73, 141,
        87, -97, -100, -94, 91, 97, 92, -104, -92, -97, 95, 92, 90, -97, -91, -101, -101, -96, -95, 95, -97, 94, -96, -102, 95, -95, 89, 92, -98, -101, -98, 99,
        112, -99, -95, -97, 111, 103, 106, -99, -98, -90, 102, 116, 117, -97, -95, -102, -99, -99, -100, 106, -101, 105, -101, -99, 113, -105, 108, 109, -93, -97, -98, 106,
        140, -75, -94, -110, 123, 132, 126, -98, -86, -82, 126, 177, 180, -86, -80, -82, -80, -90, -79, 130, -85, 115, -97, -95, 133, -81, 128, 124, -87, -105, -88, 124,
        182, -76, -88, -81, 171, 156, 130, -80, -83, -77, 133, 180, 176, -82, -78, -85, -84, -83, -82, 166, -88, 133, -83, -85, 177, -80, 162, 157, -88, -81, -79, 145,
        124, -105, -102, -111, 120, 115, 122, -111, -102, -105, 115, 118, 114, -111, -102, -104, -107, -106, -107, 120, -112, 114, -106, -109, 131, -107, 118, 118, -103, -118, -111, 127,
        131, -90, -96, -100, 118, 119, 113, -99, -99, -95, 116, 124, 120, -102, -92, -92, -94, -108, -90, 119, -104, 116, -101, -106, 125, -94, 120, 118, -98, -106, -100, 121,
        119, -95, -98, -96, 121, 126, 130, -102, -103, -95, 132, 122, 113, -105, -96, -101, -99, -102, -104, 129, -103, 129, -102, -102, 124, -102, 130, 126, -93, -97, -102, 133,
        105, -107, -111, -120, 107, 98, 113, -110, -109, -103, 105, 121, 112, -115, -112, -109, -107, -110, -107, 103, -109, 112, -111, -112, 110, -107, 107, 112, -106, -120, -101, 106,
        116, -87, -98, -99, 138, 115, 113, -92, -92, -91, 123, 106, 127, -93, -92, -95, -88, -95, -88, 113, -98, 115, -92, -95, 123, -90, 118, 120, -90, -91, -94, 111,
        114, -113, -102, -85, 105, 99, 94, -82, -78, -105, 96, 124, 152, -91, -80, -76, -79, -77, -80, 107, -115, 107, -90, -82, 110, -116, 99, 101, -82, -84, -100, 100,
        141, -91, -93, -92, 129, 128, 124, -99, -93, -94, 125, 136, 136, -93, -90, -95, -94, -95, -90, 131, -93, 129, -96, -95, 143, -93, 128, 124, -96, -91, -90, 130,
        124, -102, -106, -108, 121, 117, 116, -110, -108, -107, 113, 132, 147, -107, -105, -103, -107, -113, -103, 117, -111, 114, -112, -109, 121, -108, 120, 111, -107, -113, -113, 116,
        131, -86, -93, -92, 119, 125, 129, -91, -90, -83, 127, 125, 122, -91, -87, -92, -89, -92, -83, 126, -94, 125, -86, -89, 130, -88, 130, 127, -90, -88, -87, 125,
        135, -92, -101, -107, 137, 134, 128, -104, -105, -100, 128, 130, 138, -95, -92, -100, -98, -104, -95, 134, -102, 130, -104, -98, 135, -95, 134, 130, -104, -104, -101, 133,
        117, -134, -140, -141, 114, 117, 120, -138, -135, -135, 117, 119, 122, -136, -131, -140, -141, -138, -130, 120, -137, 123, -138, -140, 125, -139, 119, 125, -134, -141, -139, 121,
        131, -79, -79, -84, 140, 129, 128, -86, -88, -77, 129, 131, 131, -87, -79, -82, -86, -90, -84, 129, -86, 124, -84, -82, 135, -81, 128, 130, -77, -86, -87, 130,
        100, -79, -84, -80, 99, 99, 108, -76, -79, -83, 100, 104, 105, -74, -77, -83, -78, -76, -76, 105, -75, 108, -77, -85, 101, -75, 108, 97, -79, -72, -85, 106,
        132, -82, -97, -103, 136, 129, 120, -91, -91, -84, 115, 135, 142, -90, -80, -85, -84, -92, -80, 130, -95, 119, -98, -95, 138, -85, 129, 132, -83, -95, -83, 126,
        102, -92, -94, -103, 103, 101, 108, -95, -94, -96, 99, 102, 111, -94, -95, -97, -96, -98, -96, 104, -103, 101, -102, -99, 101, -91, 105, 106, -97, -99, -105, 105,
        123, -90, -91, -88, 125, 118, 118, -90, -82, -84, 118, 124, 123, -87, -88, -91, -88, -89, -86, 119, -94, 120, -90, -93, 123, -89, 122, 119, -85, -88, -91, 118,
        105, -113, -105, -106, 98, 111, 111, -108, -107, -106, 111, 105, 104, -110, -109, -110, -106, -114, -105, 107, -110, 112, -118, -105, 103, -101, 104, 107, -112, -110, -117, 113,
        121, -85, -87, -83, 119, 115, 122, -89, -91, -90, 115, 129, 122, -88, -84, -84, -86, -91, -83, 119, -93, 115, -92, -90, 118, -81, 120, 120, -94, -88, -94, 116,
        153, -84, -92, -95, 144, 145, 141, -95, -92, -84, 135, 139, 128, -94, -86, -91, -96, -98, -85, 148, -98, 136, -97, -95, 150, -92, 146, 155, -93, -98, -92, 139,
        109, -107, -112, -121, 116, 126, 134, -118, -108, -107, 124, 113, 110, -113, -105, -114, -114, -121, -105, 126, -117, 126, -115, -111, 104, -116, 128, 122, -112, -119, -116, 123,
        122, -91, -100, -109, 119, 117, 114, -95, -97, -89, 109, 121, 110, -98, -82, -96, -90, -97, -87, 112, -102, 112, -100, -100, 128, -90, 118, 116, -91, -108, -100, 117,
        82, -103, -116, -124, 108, 98, 110, -123, -111, -103, 90, 108, 110, -115, -103, -117, -114, -123, -103, 108, -130, 100, -129, -123, 89, -106, 108, 106, -107, -130, -116, 104,
        126, -87, -89, -89, 117, 118, 114, -85, -86, -86, 112, 126, 132, -86, -81, -81, -86, -83, -86, 115, -90, 118, -89, -85, 127, -87, 117, 117, -81, -90, -80, 117,
        104, -89, -84, -94, 99, 104, 93, -90, -90, -81, 103, 97, 96, -83, -87, -93, -89, -89, -86, 98, -88, 96, -89, -88, 88, -83, 100, 100, -95, -95, -84, 97,
        119, -88, -89, -95, 107, 111, 116, -87, -89, -88, 102, 128, 114, -91, -85, -96, -91, -91, -86, 107, -89, 106, -93, -91, 118, -95, 113, 112, -93, -93, -91, 105,
        110, -95, -93, -99, 118, 115, 120, -96, -95, -93, 114, 111, 119, -98, -99, -98, -97, -94, -97, 115, -97, 116, -90, -98, 123, -92, 116, 115, -101, -96, -98, 116,
        118, -120, -122, -119, 116, 118, 122, -121, -121, -118, 124, 130, 129, -122, -118, -118, -120, -122, -120, 127, -126, 122, -119, -122, 124, -119, 118, 124, -119, -121, -120, 124,
        118, -69, -70, -68, 91, 95, 94, -73, -74, -74, 98, 112, 116, -75, -79, -74, -79, -73, -75, 103, -70, 99, -62, -70, 124, -75, 111, 95, -70, -71, -79, 91,
        225, -187, -190, -195, 223, 214, 223, -193, -198, -190, 212, 231, 227, -188, -194, -197, -191, -200, -185, 224, -193, 211, -187, -193, 228, -184, 218, 216, -194, -197, -190, 222,
        197, -111, -109, -118, 196, 194, 194, -116, -120, -110, 190, 192, 194, -115, -118, -115, -115, -117, -113, 200, -113, 197, -120, -121, 197, -112, 200, 198, -112, -123, -110, 195,
        179, -168, -164, -172, 179, 168, 179, -171, -168, -159, 172, 181, 178, -170, -165, -173, -169, -174, -163, 176, -164, 171, -175, -167, 178, -168, 177, 173, -163, -174, -170, 178,
        105, -98, -107, -101, 105, 106, 108, -101, -106, -101, 103, 106, 100, -106, -99, -99, -105, -104, -108, 102, -106, 104, -101, -107, 102, -107, 102, 103, -97, -104, -99, 108,
        81, -85, -88, -84, 85, 82, 80, -81, -86, -81, 81, 83, 80, -86, -85, -87, -83, -80, -82, 80, -89, 91, -77, -84, 83, -83, 90, 89, -87, -85, -86, 87,
        139, -117, -127, -129, 133, 147, 151, -127, -126, -117, 141, 134, 126, -128, -125, -130, -124, -124, -124, 145, -128, 140, -127, -122, 142, -125, 134, 135, -128, -132, -126, 143,
        144, -118, -125, -124, 139, 144, 149, -123, -123, -114, 140, 149, 159, -126, -121, -127, -120, -120, -118, 139, -123, 148, -127, -119, 151, -125, 143, 144, -124, -126, -120, 147,
        74, -39, -42, -26, 30, 71, 40, -38, -45, -39, 66, 64, 62, -33, -36, -42, -33, -40, -37, 42, -36, 64, -27, -41, 78, -39, 73, 53, -41, -34, -39, 45,
        174, -116, -118, -119, 163, 157, 163, -116, -118, -117, 160, 160, 169, -119, -114, -119, -120, -116, -116, 163, -119, 162, -118, -121, 172, -113, 162, 163, -114, -118, -120, 159,
        164, -128, -128, -132, 159, 152, 153, -133, -130, -129, 156, 165, 162, -134, -129, -128, -130, -132, -131, 158, -133, 159, -136, -134, 163, -133, 157, 150, -131, -131, -127, 153,
        121, -99, -97, -100, 122, 124, 122, -96, -97, -95, 123, 121, 122, -102, -102, -97, -98, -99, -94, 126, -100, 124, -94, -98, 122, -94, 125, 122, -99, -97, -104, 123,
        157, -96, -101, -98, 143, 144, 149, -105, -94, -108, 143, 145, 142, -101, -105, -100, -101, -99, -103, 148, -102, 146, -97, -102, 146, -98, 145, 141, -103, -102, -104, 147,
        -7, -5, 6, 0, 2, 10, 13, 4, 2, -9, 3, -16, -15, 5, 1, 5, 5, -2, -9, -2, -4, 19, -2, 6, -11, -1, 4, 9, -5, 1, -6, 14,
        166, -145, -142, -153, 180, 172, 168, -144, -157, -140, 168, 189, 184, -144, -148, -144, -144, -142, -144, 173, -151, 159, -147, -140, 161, -151, 175, 170, -150, -147, -153, 160,
        154, -156, -160, -158, 154, 158, 163, -158, -153, -151, 155, 161, 139, -160, -162, -160, -156, -162, -154, 157, -161, 161, -157, -156, 154, -161, 160, 158, -156, -162, -158, 158,
        132, -130, -132, -134, 125, 124, 122, -134, -134, -131, 130, 134, 128, -139, -128, -131, -134, -140, -132, 130, -134, 128, -141, -135, 132, -139, 132, 126, -129, -151, -129, 128,
        148, -89, -98, -106, 140, 145, 140, -97, -100, -93, 136, 149, 145, -99, -91, -99, -92, -98, -91, 147, -95, 138, -103, -101, 142, -93, 139, 137, -95, -107, -95, 140,
        166, -127, -128, -129, 161, 160, 168, -129, -134, -120, 165, 158, 158, -128, -120, -131, -126, -127, -121, 165, -126, 159, -129, -126, 166, -128, 168, 162, -129, -131, -130, 159,
        148, -134, -137, -144, 140, 143, 136, -138, -138, -136, 143, 152, 153, -135, -134, -144, -141, -139, -136, 145, -142, 135, -139, -143, 157, -137, 144, 135, -133, -141, -139, 147,
        133, -121, -121, -122, 129, 129, 126, -122, -121, -125, 125, 125, 122, -120, -120, -120, -123, -122, -117, 125, -120, 122, -121, -118, 133, -119, 127, 124, -123, -124, -119, 123,
        141, -111, -123, -125, 128, 124, 126, -124, -120, -113, 130, 136, 135, -113, -118, -121, -114, -116, -111, 130, -118, 127, -118, -119, 136, -120, 135, 128, -116, -125, -118, 128,
        143, -134, -141, -138, 141, 131, 132, -133, -133, -139, 137, 136, 136, -129, -132, -132, -131, -141, -137, 140, -137, 128, -128, -141, 144, -138, 132, 127, -133, -137, -138, 136,
        159, -131, -131, -138, 162, 160, 166, -134, -132, -128, 153, 166, 158, -132, -134, -127, -133, -137, -126, 160, -125, 158, -132, -135, 163, -124, 159, 155, -134, -137, -132, 162,
        146, -125, -124, -123, 128, 142, 139, -121, -121, -120, 137, 145, 141, -128, -134, -129, -127, -124, -121, 141, -122, 138, -120, -129, 143, -121, 139, 140, -137, -124, -128, 139,
        132, -140, -146, -142, 133, 139, 143, -148, -144, -141, 140, 128, 118, -144, -140, -149, -143, -151, -144, 139, -150, 142, -147, -149, 134, -137, 140, 143, -138, -150, -140, 142,
        169, -119, -119, -120, 156, 164, 162, -117, -122, -116, 167, 163, 164, -119, -117, -119, -115, -122, -119, 160, -114, 165, -122, -121, 166, -118, 160, 160, -125, -118, -111, 165,
        105, -133, -131, -120, 117, 108, 117, -128, -136, -130, 114, 109, 108, -129, -127, -123, -127, -122, -124, 116, -122, 114, -127, -121, 113, -124, 108, 111, -131, -124, -129, 118,
        176, -132, -118, -123, 176, 183, 190, -121, -126, -122, 182, 171, 174, -126, -120, -122, -117, -125, -126, 176, -122, 187, -125, -119, 178, -127, 184, 180, -117, -125, -129, 184,
        43, -9, -16, -13, 45, 56, 51, -9, -11, -18, 55, 52, 51, -12, -16, -14, -12, -12, -13, 56, -18, 51, -9, -22, 52, -9, 64, 56, -17, -17, -16, 63,
        204, -92, -100, -106, 202, 187, 182, -94, -97, -92, 179, 202, 206, -94, -97, -96, -94, -104, -89, 193, -100, 174, -95, -104, 199, -96, 186, 196, -100, -103, -102, 187,
        153, -115, -114, -112, 144, 142, 143, -111, -120, -117, 144, 153, 162, -116, -115, -115, -108, -120, -113, 144, -113, 143, -118, -111, 158, -116, 141, 148, -115, -110, -110, 149,
        138, -88, -79, -83, 137, 141, 141, -86, -85, -86, 141, 142, 136, -84, -82, -87, -77, -82, -85, 139, -77, 143, -78, -78, 140, -83, 143, 140, -79, -78, -79, 138,
        138, -114, -119, -119, 131, 135, 136, -114, -119, -121, 137, 138, 136, -112, -123, -114, -116, -116, -114, 133, -112, 137, -113, -119, 134, -117, 134, 134, -118, -116, -118, 141,
        155, -124, -118, -118, 141, 160, 157, -124, -127, -128, 152, 144, 137, -121, -126, -123, -123, -114, -119, 149, -118, 153, -116, -118, 151, -118, 154, 147, -122, -118, -116, 155,
        126, -86, -80, -72, 130, 130, 135, -82, -81, -82, 130, 125, 132, -86, -84, -81, -78, -85, -79, 128, -88, 127, -78, -81, 126, -81, 130, 135, -75, -80, -84, 126,
        81, -70, -60, -62, 84, 89, 93, -62, -57, -64, 82, 86, 86, -62, -64, -60, -59, -67, -73, 83, -57, 85, -62, -65, 91, -64, 87, 86, -68, -63, -61, 85,
        54, -31, -28, -22, 70, 67, 64, -28, -36, -41, 67, 55, 57, -28, -38, -38, -31, -31, -34, 62, -27, 63, -28, -31, 59, -28, 65, 62, -27, -36, -22, 68,
        170, -116, -117, -122, 171, 166, 170, -117, -119, -113, 174, 172, 168, -119, -120, -119, -122, -119, -120, 168, -121, 171, -116, -121, 169, -120, 173, 169, -119, -124, -117, 171,
        171, -109, -115, -117, 165, 169, 167, -108, -112, -111, 168, 170, 191, -113, -112, -113, -115, -116, -111, 167, -115, 168, -112, -116, 179, -112, 170, 168, -110, -114, -113, 168,
        145, -118, -125, -116, 143, 141, 147, -123, -119, -116, 149, 147, 163, -130, -121, -121, -120, -121, -119, 143, -128, 145, -121, -120, 145, -122, 142, 144, -120, -119, -119, 144,
        140, -120, -123, -123, 132, 136, 139, -119, -117, -119, 130, 136, 131, -121, -118, -123, -122, -120, -118, 138, -120, 129, -125, -123, 136, -116, 131, 134, -120, -127, -123, 134,
        144, -129, -136, -139, 130, 135, 141, -136, -133, -131, 136, 136, 134, -136, -126, -135, -136, -141, -130, 140, -140, 139, -147, -143, 142, -132, 137, 139, -133, -148, -134, 140,
        160, -119, -118, -116, 153, 158, 158, -119, -120, -117, 157, 149, 151, -117, -121, -121, -117, -118, -114, 155, -125, 160, -117, -115, 158, -119, 163, 159, -117, -117, -118, 158,
        114, -103, -107, -113, 117, 116, 117, -106, -107, -103, 119, 115, 119, -105, -110, -109, -111, -112, -105, 111, -113, 115, -110, -109, 112, -111, 121, 121, -107, -115, -110, 115,
        132, -92, -105, -98, 126, 115, 117, -103, -98, -97, 116, 128, 128, -101, -91, -104, -97, -105, -92, 126, -104, 120, -105, -107, 132, -96, 127, 124, -97, -109, -101, 123,
        150, -115, -126, -118, 145, 150, 148, -124, -119, -122, 146, 156, 159, -118, -113, -125, -113, -123, -115, 145, -118, 149, -120, -125, 151, -123, 147, 149, -122, -120, -121, 143,
        146, -104, -100, -100, 146, 152, 152, -109, -106, -109, 155, 154, 154, -105, -109, -109, -112, -102, -108, 155, -109, 154, -98, -106, 151, -104, 148, 148, -100, -107, -110, 153,
        173, -90, -93, -98, 177, 160, 149, -92, -96, -88, 165, 179, 193, -95, -88, -93, -87, -94, -91, 165, -94, 163, -95, -95, 167, -87, 168, 162, -94, -101, -97, 154,
        143, -124, -124, -119, 143, 148, 145, -122, -126, -117, 143, 133, 129, -123, -117, -121, -118, -119, -117, 144, -123, 141, -120, -120, 134, -122, 141, 147, -122, -123, -114, 144,
        143, -111, -123, -119, 134, 127, 128, -115, -122, -115, 127, 132, 140, -117, -114, -123, -120, -126, -114, 137, -120, 131, -124, -119, 135, -113, 129, 138, -118, -126, -116, 135,
        137, -133, -130, -118, 138, 146, 141, -115, -116, -137, 137, 136, 129, -117, -117, -122, -123, -116, -118, 143, -132, 140, -121, -122, 138, -132, 142, 141, -116, -115, -133, 138,
        131, -104, -109, -113, 125, 131, 136, -113, -110, -104, 131, 126, 121, -106, -110, -109, -106, -108, -105, 126, -114, 129, -109, -112, 125, -109, 126, 133, -104, -106, -112, 127,
        135, -102, -99, -100, 129, 136, 123, -101, -105, -107, 125, 131, 128, -103, -108, -108, -105, -108, -107, 138, -102, 122, -102, -105, 135, -103, 130, 130, -104, -101, -107, 130,
        154, -116, -125, -120, 152, 147, 144, -118, -116, -111, 147, 151, 162, -116, -117, -120, -114, -119, -112, 149, -124, 146, -113, -124, 150, -114, 149, 151, -119, -119, -118, 151,
        159, -108, -110, -113, 150, 150, 150, -114, -113, -110, 148, 161, 156, -117, -105, -113, -112, -112, -110, 159, -113, 141, -111, -112, 164, -111, 152, 147, -110, -114, -111, 147,
        163, -100, -107, -109, 168, 149, 136, -107, -107, -100, 132, 166, 172, -103, -108, -106, -104, -110, -97, 155, -112, 140, -109, -110, 177, -102, 150, 151, -102, -111, -101, 147,
        153, -109, -120, -121, 151, 140, 138, -118, -116, -116, 130, 158, 163, -117, -114, -119, -117, -122, -111, 141, -122, 130, -119, -121, 148, -111, 138, 141, -117, -122, -112, 138,
        156, -114, -117, -118, 136, 129, 135, -120, -122, -117, 135, 157, 151, -120, -113, -117, -114, -121, -116, 143, -118, 131, -126, -118, 163, -116, 135, 136, -118, -127, -114, 139,
        151, -106, -109, -107, 157, 160, 162, -108, -109, -108, 164, 141, 148, -108, -105, -108, -111, -114, -107, 159, -109, 164, -109, -109, 148, -107, 162, 157, -112, -111, -108, 157,
        145, -110, -113, -115, 143, 151, 155, -115, -108, -110, 151, 135, 131, -118, -108, -113, -114, -111, -113, 149, -114, 147, -108, -114, 143, -114, 152, 153, -116, -114, -113, 151,
        171, -95, -100, -104, 167, 171, 168, -98, -95, -99, 158, 166, 166, -102, -95, -96, -99, -101, -93, 166, -103, 162, -100, -98, 172, -100, 168, 164, -98, -101, -102, 165,
        136, -119, -117, -111, 147, 145, 151, -115, -115, -122, 146, 134, 140, -117, -116, -113, -112, -113, -113, 147, -124, 148, -115, -116, 136, -123, 144, 145, -119, -115, -123, 145,
        150, -111, -117, -116, 153, 151, 154, -116, -116, -111, 150, 155, 150, -118, -113, -113, -115, -118, -110, 154, -117, 150, -117, -114, 148, -114, 151, 151, -117, -118, -114, 151,
        148, -116, -123, -124, 138, 146, 143, -119, -120, -119, 146, 143, 141, -119, -119, -118, -115, -118, -113, 142, -122, 144, -117, -116, 145, -118, 147, 145, -119, -120, -117, 150,
        264, -240, -244, -238, 257, 248, 253, -237, -236, -228, 248, 261, 260, -246, -230, -236, -237, -234, -232, 255, -240, 247, -231, -241, 261, -240, 259, 253, -231, -238, -240, 255,
        269, -243, -259, -253, 270, 256, 260, -251, -249, -248, 260, 271, 272, -253, -249, -254, -248, -252, -244, 268, -257, 261, -257, -257, 270, -250, 263, 263, -249, -259, -248, 261,
        254, -235, -247, -242, 251, 244, 245, -243, -242, -235, 244, 251, 249, -243, -238, -242, -244, -243, -237, 250, -249, 246, -244, -244, 250, -233, 251, 248, -239, -244, -242, 246,
        277, -262, -272, -273, 269, 263, 268, -273, -271, -269, 260, 280, 274, -276, -268, -271, -273, -279, -264, 262, -276, 267, -273, -275, 274, -272, 263, 261, -281, -277, -272, 265,
        242, -231, -239, -238, 238, 237, 236, -241, -236, -228, 233, 242, 237, -243, -228, -237, -237, -237, -234, 237, -240, 236, -241, -237, 240, -236, 238, 231, -232, -239, -234, 236,
        291, -262, -278, -279, 290, 282, 279, -279, -274, -265, 275, 287, 288, -273, -269, -269, -267, -275, -266, 289, -278, 285, -277, -274, 291, -269, 280, 283, -270, -288, -276, 285,
        247, -240, -258, -262, 244, 242, 249, -259, -249, -243, 236, 248, 248, -255, -244, -256, -251, -267, -246, 245, -264, 235, -263, -266, 248, -247, 243, 246, -251, -263, -259, 238,
        278, -272, -276, -275, 268, 261, 263, -271, -274, -268, 263, 272, 268, -268, -266, -272, -271, -277, -269, 271, -279, 261, -282, -277, 270, -272, 268, 264, -269, -283, -276, 265,
        292, -256, -266, -270, 292, 271, 274, -266, -267, -263, 274, 293, 286, -265, -264, -262, -264, -264, -261, 283, -270, 266, -272, -269, 289, -258, 282, 277, -262, -268, -268, 274,
        284, -253, -260, -269, 282, 271, 269, -266, -263, -263, 269, 281, 287, -267, -258, -264, -269, -270, -261, 282, -261, 271, -272, -266, 287, -262, 274, 276, -263, -275, -264, 270,
        295, -251, -254, -266, 288, 267, 263, -255, -249, -252, 264, 298, 296, -266, -242, -262, -257, -259, -252, 277, -262, 264, -272, -263, 295, -256, 275, 276, -258, -266, -261, 276,
        284, -257, -271, -272, 273, 267, 269, -268, -263, -259, 263, 290, 289, -273, -264, -267, -264, -274, -262, 280, -276, 268, -277, -271, 285, -266, 273, 274, -264, -282, -274, 269,
        283, -262, -275, -274, 270, 271, 272, -277, -270, -267, 261, 278, 273, -271, -265, -272, -273, -277, -267, 269, -281, 266, -277, -275, 277, -269, 264, 266, -270, -281, -274, 268,
        266, -255, -259, -261, 266, 271, 276, -255, -259, -260, 273, 274, 273, -264, -257, -256, -260, -253, -257, 274, -266, 274, -262, -259, 269, -256, 268, 269, -260, -265, -257, 268,
        263, -257, -259, -263, 258, 261, 252, -264, -263, -259, 250, 268, 258, -264, -258, -262, -263, -262, -254, 261, -269, 258, -259, -267, 256, -255, 260, 252, -260, -261, -256, 256,
        274, -241, -261, -265, 262, 261, 260, -260, -248, -252, 254, 273, 284, -259, -249, -254, -254, -260, -242, 260, -263, 256, -265, -258, 273, -249, 264, 256, -252, -264, -251, 265,
        260, -243, -260, -252, 262, 246, 253, -251, -250, -255, 243, 265, 276, -254, -247, -252, -255, -250, -247, 251, -256, 251, -255, -256, 266, -247, 248, 248, -251, -256, -253, 258,
        268, -253, -260, -266, 267, 265, 265, -265, -267, -261, 258, 272, 267, -264, -260, -260, -267, -272, -257, 267, -267, 262, -271, -272, 268, -260, 268, 265, -262, -274, -268, 264,
        259, -267, -278, -284, 255, 263, 260, -279, -279, -273, 259, 259, 254, -283, -274, -277, -279, -277, -264, 254, -284, 257, -289, -282, 257, -269, 261, 256, -276, -283, -278, 252,
        288, -265, -275, -281, 275, 278, 280, -271, -271, -269, 271, 284, 282, -273, -262, -273, -275, -275, -267, 276, -277, 269, -278, -276, 287, -268, 275, 279, -275, -275, -275, 271,
        284, -268, -278, -277, 269, 274, 276, -271, -274, -265, 269, 288, 278, -274, -266, -269, -270, -279, -266, 278, -277, 266, -278, -273, 285, -274, 273, 269, -268, -275, -276, 271,
        286, -259, -277, -276, 275, 267, 267, -272, -270, -263, 266, 279, 280, -272, -263, -269, -272, -274, -263, 268, -273, 267, -279, -279, 279, -269, 270, 265, -271, -276, -267, 271,
        273, -252, -263, -265, 273, 269, 259, -260, -254, -257, 266, 275, 276, -266, -252, -253, -263, -257, -255, 276, -260, 260, -265, -266, 277, -261, 269, 265, -255, -267, -261, 272,
        262, -249, -254, -263, 250, 254, 254, -259, -258, -251, 254, 257, 254, -256, -249, -255, -257, -262, -247, 256, -262, 253, -269, -266, 258, -251, 257, 255, -248, -267, -252, 258,
        248, -266, -272, -272, 245, 245, 249, -272, -274, -265, 248, 244, 229, -274, -270, -273, -268, -273, -263, 252, -277, 245, -274, -275, 247, -269, 247, 245, -266, -275, -275, 252,
        273, -253, -259, -259, 273, 264, 268, -256, -254, -257, 268, 271, 270, -261, -251, -264, -261, -260, -249, 270, -259, 268, -260, -266, 278, -257, 267, 269, -254, -256, -258, 268,
        287, -255, -260, -260, 278, 279, 279, -262, -253, -252, 268, 286, 285, -264, -257, -259, -254, -265, -252, 283, -259, 277, -258, -263, 280, -257, 277, 277, -257, -259, -261, 273,
        272, -252, -267, -269, 274, 256, 258, -272, -264, -248, 265, 272, 274, -260, -245, -252, -258, -262, -248, 267, -259, 255, -267, -270, 280, -258, 260, 268, -262, -279, -251, 266,
        267, -263, -272, -277, 260, 265, 261, -272, -262, -257, 260, 256, 266, -266, -261, -273, -267, -274, -266, 267, -270, 255, -273, -277, 265, -263, 264, 261, -265, -271, -270, 265,
        287, -247, -261, -273, 263, 264, 260, -255, -260, -256, 254, 285, 283, -259, -249, -260, -260, -264, -242, 265, -258, 262, -274, -270, 289, -247, 264, 262, -258, -276, -259, 257,
        270, -255, -269, -263, 262, 259, 263, -259, -261, -253, 262, 269, 261, -262, -255, -264, -260, -270, -253, 264, -266, 264, -268, -266, 270, -257, 267, 259, -259, -273, -266, 264,
        254, -258, -266, -266, 258, 252, 249, -264, -263, -260, 244, 248, 248, -269, -259, -268, -265, -275, -261, 251, -271, 247, -280, -267, 248, -267, 255, 245, -264, -277, -268, 250,
        273, -253, -265, -267, 268, 265, 257, -266, -257, -260, 257, 272, 273, -259, -250, -265, -262, -266, -252, 258, -266, 252, -263, -266, 274, -259, 257, 259, -257, -270, -259, 266,
        286, -255, -261, -269, 273, 272, 268, -259, -264, -256, 269, 281, 274, -263, -252, -259, -264, -266, -254, 281, -266, 267, -267, -262, 288, -256, 274, 271, -259, -264, -261, 273,
        274, -249, -257, -255, 271, 263, 259, -258, -257, -248, 267, 276, 279, -257, -247, -253, -255, -258, -247, 264, -257, 260, -256, -262, 270, -253, 268, 268, -255, -258, -259, 264,
        288, -251, -269, -280, 272, 281, 277, -265, -264, -257, 277, 300, 285, -264, -254, -261, -265, -275, -250, 277, -266, 273, -280, -269, 282, -262, 275, 273, -263, -279, -264, 276,
        280, -258, -270, -285, 273, 269, 263, -274, -269, -264, 272, 283, 284, -275, -257, -272, -268, -283, -262, 260, -277, 263, -278, -278, 285, -269, 268, 274, -264, -280, -275, 268,
        280, -242, -255, -261, 270, 266, 263, -260, -254, -251, 263, 275, 270, -259, -248, -251, -256, -254, -251, 268, -260, 261, -261, -259, 271, -255, 267, 265, -252, -261, -257, 264,
        297, -237, -247, -258, 269, 263, 261, -251, -248, -244, 260, 307, 305, -246, -238, -246, -251, -252, -239, 278, -249, 259, -251, -257, 290, -247, 269, 261, -245, -265, -245, 270,
        290, -238, -244, -249, 279, 272, 270, -248, -251, -243, 275, 283, 286, -251, -241, -249, -246, -248, -246, 279, -246, 278, -246, -249, 283, -243, 280, 277, -244, -251, -244, 275,
        271, -247, -248, -247, 271, 275, 273, -248, -240, -247, 272, 265, 262, -257, -243, -246, -258, -248, -246, 272, -247, 274, -245, -252, 272, -243, 274, 267, -247, -246, -256, 274,
        282, -244, -260, -266, 261, 271, 272, -264, -257, -247, 270, 276, 264, -259, -254, -256, -263, -260, -247, 272, -261, 270, -264, -266, 273, -249, 275, 270, -254, -264, -261, 266,
        286, -250, -262, -265, 263, 264, 267, -258, -260, -252, 267, 276, 284, -260, -250, -264, -258, -263, -254, 277, -260, 265, -263, -267, 286, -254, 267, 266, -256, -265, -264, 273,
        286, -240, -251, -251, 276, 272, 265, -251, -249, -242, 266, 290, 289, -250, -244, -249, -251, -253, -241, 276, -248, 263, -253, -249, 289, -245, 283, 280, -251, -257, -251, 266,
        277, -248, -259, -265, 264, 260, 260, -259, -256, -244, 261, 276, 273, -257, -247, -252, -257, -264, -242, 264, -256, 259, -260, -260, 272, -253, 264, 264, -253, -263, -255, 263,
        255, -254, -265, -270, 253, 253, 262, -267, -261, -252, 252, 254, 250, -264, -258, -258, -267, -266, -253, 260, -263, 256, -267, -266, 260, -256, 252, 253, -258, -273, -265, 254,
        285, -230, -234, -233, 287, 277, 277, -237, -232, -237, 277, 275, 294, -236, -232, -235, -233, -237, -232, 280, -237, 277, -236, -235, 296, -234, 283, 282, -232, -233, -232, 282,
        288, -224, -236, -248, 299, 279, 274, -232, -235, -228, 275, 293, 309, -229, -227, -232, -236, -239, -223, 274, -242, 267, -239, -236, 308, -227, 279, 287, -234, -243, -232, 274,
        274, -240, -245, -240, 273, 272, 278, -248, -250, -249, 273, 277, 283, -244, -243, -246, -254, -248, -247, 271, -245, 264, -249, -249, 279, -246, 270, 270, -242, -251, -254, 268,
        263, -244, -254, -257, 272, 272, 275, -250, -244, -253, 270, 269, 271, -251, -246, -250, -253, -252, -250, 273, -249, 267, -246, -251, 269, -242, 272, 265, -248, -249, -251, 267,
        265, -257, -264, -269, 258, 256, 259, -265, -263, -254, 258, 274, 267, -261, -261, -265, -265, -269, -257, 255, -270, 255, -266, -269, 275, -263, 257, 263, -260, -272, -268, 253,
        268, -255, -262, -255, 263, 261, 255, -262, -258, -255, 259, 267, 256, -258, -250, -254, -257, -260, -255, 266, -259, 257, -258, -261, 269, -257, 257, 256, -253, -263, -261, 261,
        265, -262, -275, -268, 252, 244, 248, -260, -266, -266, 248, 265, 261, -264, -250, -259, -264, -272, -253, 255, -281, 250, -268, -271, 268, -272, 253, 251, -262, -269, -273, 247,
        273, -248, -258, -259, 273, 261, 268, -259, -254, -256, 258, 282, 281, -261, -245, -251, -257, -254, -251, 274, -255, 263, -261, -259, 277, -255, 268, 266, -251, -265, -253, 263,
        281, -224, -242, -242, 273, 274, 273, -241, -234, -235, 276, 284, 280, -237, -225, -238, -235, -240, -230, 277, -237, 277, -241, -236, 286, -231, 272, 278, -232, -246, -236, 275,
        283, -236, -240, -247, 273, 276, 268, -237, -234, -234, 253, 281, 274, -241, -235, -241, -239, -239, -237, 277, -249, 247, -239, -241, 277, -234, 271, 273, -238, -237, -243, 261,
        264, -228, -227, -229, 266, 258, 266, -226, -226, -222, 258, 267, 263, -226, -229, -226, -229, -227, -228, 267, -235, 262, -232, -231, 268, -224, 268, 259, -229, -225, -227, 258,
        256, -247, -249, -257, 251, 253, 256, -255, -250, -240, 254, 252, 253, -249, -247, -252, -249, -253, -244, 258, -249, 254, -257, -254, 253, -245, 255, 253, -251, -252, -247, 256,
        262, -250, -257, -254, 257, 251, 256, -257, -254, -247, 256, 253, 259, -254, -251, -256, -260, -255, -253, 259, -254, 251, -254, -258, 257, -253, 255, 251, -254, -252, -254, 254,
        277, -243, -252, -257, 278, 254, 252, -251, -245, -246, 260, 290, 287, -248, -245, -253, -255, -252, -239, 270, -251, 257, -251, -249, 271, -250, 264, 269, -247, -259, -253, 255,
        263, -261, -275, -275, 241, 245, 251, -271, -270, -260, 252, 255, 259, -275, -260, -267, -272, -277, -262, 251, -272, 252, -278, -271, 261, -267, 253, 248, -272, -277, -272, 255,
        281, -248, -264, -266, 270, 265, 253, -257, -258, -254, 260, 271, 273, -255, -249, -255, -253, -264, -248, 262, -265, 257, -264, -258, 273, -248, 264, 268, -247, -266, -259, 268,
        270, -247, -258, -266, 259, 255, 257, -265, -258, -247, 252, 271, 263, -256, -251, -263, -254, -265, -248, 262, -265, 252, -268, -262, 273, -251, 262, 257, -253, -264, -253, 263,
        255, -237, -239, -244, 254, 246, 250, -236, -241, -233, 244, 261, 256, -237, -237, -234, -239, -238, -227, 252, -239, 244, -240, -239, 255, -237, 256, 253, -242, -243, -241, 252,
        -1, -3, -5, -1, 5, 4, 4, 6, 4, -1, -2, 4, -2, 3, 1, 3, 5, -4, 1, 2, 0, 0, 2, 4, 1, 0, 4, 4, 1, -4, 4, 2,
        -1, 2, -4, 0, 1, 0, 4, -1, -4, 2, -2, -2, 1, -1, 0, 3, -1, -3, -3, 1, -5, 5, 3, -4, 4, 2, -2, 1, 3, 2, -5, 3,
        1, -2, 4, 3, -1, 0, 3, -4, 5, 3, 5, -6, -1, -2, 4, -2, 0, 4, 5, 4, 3, 3, 5, 0, 1, 3, 5, 0, -1, -1, -5, -4,
        5, -1, 2, -2, -3, -5, -5, 0, 4, 5, -4, 0, 3, 1, 3, 1, 4, 4, 1, 1, 4, 3, 2, -2, 3, 2, 3, 0, 1, 3, 0, 0,
        3, -1, 4, 0, 4, 3, -4, 4, 2, -1, -5, 2, 3, -5, -4, 2, 4, -3, 0, 3, -3, -3, -1, 5, 1, -4, 5, 0, 1, -5, 5, -4,
        5, -1, -2, 5, 5, 4, 5, 3, 4, 0, 5, 1, 5, -1, 2, 3, -1, 5, -4, -5, 5, 4, 3, 4, -4, 4, 5, -5, 0, 1, 1, 0,
        4, 0, 5, -5, 3, -5, -3, 4, -2, 3, 5, -2, 2, 0, -4, -3, 4, 3, -5, -1, -2, 0, 4, 4, -2, -1, 4, -4, 1, 5, -5, 1,
        3, 5, 4, 4, -1, -4, 5, -5, -2, -4, 4, -3, 1, -2, 0, 3, -5, 1, -2, 1, 3, 2, -4, 2, -3, 0, 3, -1, 5, -5, 3, -2,
        1, 5, 4, 3, 1, 4, -4, -3, 0, 5, 0, 1, -3, -5, 4, 1, 4, 3, 5, 4, 3, 3, -3, 4, -4, 2, -3, -2, 1, -5, 4, 0,
        -5, -3, -4, 1, 0, -4, 1, -3, 5, 4, -3, 1, 3, -1, -4, -1, 4, 3, 2, 3, -4, 5, -1, 0, -5, -2, 3, 0, -3, -5, 5, 0,
        0, 2, -4, -4, -1, 1, 1, 1, -1, 0, -3, 1, 4, -5, -1, -5, 5, 1, -2, 2, 0, 4, 1, -3, -4, -1, 5, 2, 4, -2, 1, 4,
        1, -3, -5, 2, 4, 2, 1, 1, 0, -3, 2, 0, -4, -5, -4, -4, -1, 1, 0, -1, 1, -5, 3, -5, -2, -2, -5, 3, -2, 4, 2, -4,
        6, -2, -4, -2, 4, -5, 4, -1, 1, 1, -3, 0, -3, 4, 5, -3, 3, -5, -2, -2, -4, 6, -5, 0, 4, 2, -3, -5, 5, 2, -3, 0,
        0, 4, -5, 5, -5, 2, -2, 5, 0, 4, 4, -4, 4, 3, 3, -2, -4, -4, -1, 1, -1, -2, 0, 4, -4, -5, 2, -4, -4, 0, 3, -3,
        -5, 5, -4, -5, -3, 3, 3, 5, -3, 0, 4, 4, 0, -4, -1, -1, -2, 1, -1, 3, 4, 2, -3, 3, 3, -5, -2, 5, 0, -3, 2, -5,
        5, 3, 3, -3, -2, 3, 4, -1, 2, -1, 3, -3, 2, 3, 2, 2, -2, 5, 3, -3, 2, 2, 5, 3, 0, -5, 4, -1, 5, -2, 0, -4,
        56, -30, -34, -25, 56, 59, 53, -25, -34, -30, 56, 53, 59, -26, -30, -18, -32, -29, -32, 52, -32, 52, -27, -25, 54, -26, 55, 58, -28, -30, -31, 59,
        88, -47, -48, -39, 88, 86, 79, -44, -51, -42, 83, 85, 85, -47, -41, -38, -49, -50, -41, 87, -55, 83, -51, -42, 88, -49, 86, 86, -50, -53, -47, 85,
        4, 5, 1, -2, -5, 5, -5, 5, 1, -3, -2, 1, -5, -5, 0, 3, -4, 1, 2, 0, -5, 2, 0, 0, 1, 2, 4, 1, -4, -3, -5, -2,
        6, -1, 0, -3, -2, 3, 5, 0, 5, -5, -5, -4, 2, 1, -5, -3, 2, 5, 5, -2, -5, 5, 4, 1, 2, 5, -5, 4, 0, 3, -4, -4,
        4, 2, -1, 1, -4, 2, -1, -2, 1, -5, -5, -5, 4, 3, 3, -3, -5, 0, 5, 4, -1, 3, 4, -4, 1, -5, -4, 0, -5, -2, 4, -1,
        -2, 3, -5, -2, 3, 4, 2, -2, 5, -5, 3, -4, 4, 2, -2, -5, -2, -2, 5, 3, 0, 3, -2, -1, 3, 2, -1, -1, -2, 1, -1, -1,
        3, -3, -5, 0, -6, 4, -2, 3, 5, 3, -2, -4, -5, 1, 4, -4, 1, 3, 2, -4, -2, 0, 3, -2, 4, 2, 5, -4, -2, 1, 3, 3,
        -1, -2, 2, 3, 2, -4, -5, 2, 2, -5, -1, -1, 4, 0, 5, 4, 5, -3, 0, 0, -1, 4, -2, -5, 2, 3, -3, 5, -3, 1, -5, 4,
        -4, 2, 2, 5, -4, 5, 5, 5, 0, -3, -1, -3, 2, 4, 2, 1, 1, -1, -2, -4, 0, 2, 4, 0, 3, -5, 2, -3, -4, -1, 0, -3,
        -102, 158, 167, 171, -104, -90, -94, 175, 172, 165, -90, -97, -99, 164, 165, 170, 166, 174, 158, -93, 169, -94, 181, 170, -101, 168, -96, -94, 168, 173, 165, -92,
        -18, 21, 17, 22, -14, -18, -13, 15, 17, 15, -14, -14, -22, 19, 14, 13, 16, 17, 19, -15, 19, -19, 20, 17, -19, 15, -17, -18, 16, 17, 16, -18,
        4, 0, 0, -3, 3, -2, 4, 3, 2, 0, 2, -2, -2, 4, -3, 0, -3, 2, -5, 2, 2, -1, -1, 5, 5, 3, 2, -5, -3, 1, -4, 3,
        -29, 22, 21, 26, -20, -28, -31, 21, 19, 21, -24, -32, -22, 21, 24, 20, 21, 26, 18, -22, 27, -19, 28, 25, -29, 25, -29, -26, 25, 23, 25, -21,
        -44, 84, 85, 88, -45, -37, -33, 84, 86, 89, -37, -50, -50, 80, 82, 86, 81, 86, 76, -42, 89, -39, 89, 89, -49, 84, -40, -39, 77, 91, 85, -42,
        -57, 62, 60, 60, -64, -57, -59, 58, 63, 60, -63, -60, -67, 61, 60, 64, 56, 66, 56, -67, 65, -55, 63, 60, -59, 65, -61, -62, 61, 65, 57, -61,
        63, -14, -13, -12, 53, 52, 47, -11, -13, -3, 46, 47, 71, -8, -1, -4, -7, -9, -11, 48, -15, 52, -1, -10, 45, -14, 42, 45, -2, -17, -6, 49,
        -131, 13, 29, 29, -123, -124, -121, 24, 20, 17, -129, -130, -129, 28, 14, 25, 27, 23, 17, -127, 28, -120, 22, 23, -124, 21, -127, -124, 18, 26, 20, -124,
        52, -21, -27, -31, 50, 55, 52, -28, -15, -21, 54, 54, 55, -20, -20, -21, -25, -25, -12, 58, -19, 55, -13, -18, 49, -10, 60, 52, -23, -28, -26, 60,
        31, 39, 41, 40, 26, 29, 35, 43, 36, 38, 28, 21, 20, 45, 35, 45, 39, 34, 35, 27, 37, 29, 38, 45, 26, 37, 31, 28, 34, 41, 41, 29,
        15, 35, 45, 53, 13, 31, 24, 46, 40, 45, 23, 16, 29, 49, 44, 41, 43, 44, 38, 15, 48, 25, 41, 47, 8, 48, 27, 19, 34, 53, 50, 25,
        14, 24, 25, 32, 7, 11, 10, 39, 34, 35, 5, 9, -2, 23, 31, 31, 38, 39, 37, 10, 42, 9, 25, 33, 18, 41, 6, 11, 33, 33, 30, 11,
        17, 47, 36, 39, 20, 15, 19, 40, 31, 37, 16, 23, 27, 43, 43, 42, 40, 39, 40, 22, 40, 15, 42, 34, 24, 32, 15, 17, 38, 37, 37, 23,
        31, -39, -35, -2, 27, 22, 25, 4, 2, -36, 25, 45, 41, -6, -4, 5, -8, 5, -4, 23, -52, 28, -15, -1, 30, -44, 30, 23, 1, 0, -34, 31,
        0, 21, 18, 27, 1, 4, 6, 17, 17, 21, 9, 0, -3, 21, 13, 19, 22, 25, 21, 5, 19, 9, 27, 21, -3, 20, 9, 0, 21, 26, 19, 4,
        -28, 12, 19, 30, -25, -15, -23, 17, 21, 17, -18, -25, -24, 23, 23, 22, 19, 18, 22, -18, 16, -16, 10, 19, -19, 1, -20, -19, 21, 22, 16, -22,
        -35, 22, 18, 32, -26, -16, -18, 24, 22, 14, -25, -40, -34, 21, 12, 26, 26, 37, 15, -21, 23, -17, 37, 25, -36, 15, -19, -20, 22, 39, 22, -11,
        -10, 7, 10, 9, -9, 4, -1, 12, 7, 7, 0, -19, -19, 6, -1, 5, 7, 7, -1, 0, 14, 6, 8, 13, -8, 7, 6, -2, 2, 9, 5, 7,
        6, 20, 16, 9, 1, 3, 17, 14, 16, 19, 1, 10, -4, 16, 24, 12, 14, 7, 22, 6, 12, 12, 0, 9, 14, 18, 2, 7, 20, 1, 15, 8,
        10, 31, 32, 31, 19, 18, 22, 39, 23, 30, 23, 13, 11, 32, 30, 33, 32, 31, 29, 16, 34, 23, 33, 29, 14, 26, 17, 11, 32, 35, 34, 12,
        34, 46, 43, 41, 33, 59, 49, 42, 43, 38, 55, 19, 0, 41, 36, 41, 44, 39, 38, 45, 38, 53, 37, 43, 35, 39, 52, 59, 45, 46, 40, 53,
        24, 24, 24, 24, 26, 27, 27, 21, 20, 22, 25, 24, 39, 24, 16, 25, 15, 30, 18, 22, 25, 29, 31, 28, 24, 24, 26, 28, 26, 26, 25, 23,
        -4, 25, 22, 24, 9, 26, 32, 21, 27, 23, 29, -5, 13, 23, 20, 22, 22, 23, 18, 12, 23, 24, 27, 23, -2, 18, 17, 21, 18, 27, 21, 26,
        -30, 32, 23, 15, -44, -43, -37, 25, 30, 19, -44, -41, -37, 27, 31, 25, 31, 26, 25, -41, 21, -44, 22, 18, -42, 20, -44, -45, 22, 17, 29, -41,
        5, -2, -7, -6, -4, 15, 4, -14, -12, -11, 5, -9, -7, -10, -11, -4, -14, -12, -6, -5, -6, 10, -8, -11, -3, -9, 17, 11, -3, -7, -13, -1,
        22, 27, 25, 27, 20, 27, 27, 23, 25, 32, 25, 21, 14, 31, 27, 25, 30, 28, 24, 24, 26, 22, 18, 28, 20, 28, 27, 23, 29, 22, 30, 27,
        20, 18, 22, 26, 21, 24, 30, 21, 22, 17, 27, 18, 15, 20, 11, 19, 18, 23, 17, 23, 22, 26, 25, 20, 18, 20, 22, 20, 16, 31, 20, 25,
        18, 11, 13, 17, 13, 23, 17, 10, 15, 12, 24, 9, -5, 10, 14, 12, 13, 13, 10, 12, 7, 18, 12, 13, 17, 12, 17, 19, 13, 14, 6, 17,
        16, 16, 14, 12, 35, 15, 17, 19, 16, 20, 20, 19, 22, 12, 18, 15, 13, 12, 17, 18, 16, 14, 15, 16, 28, 15, 16, 15, 18, 11, 12, 12,
        28, 20, 27, 13, 36, 40, 48, 13, 17, 17, 39, 19, 21, 16, 21, 17, 20, 16, 11, 36, 25, 45, 23, 20, 32, 19, 40, 36, 20, 19, 27, 39,
        11, 18, 20, 28, 20, 14, 21, 21, 20, 11, 14, 14, 12, 21, 22, 19, 17, 13, 23, 15, 25, 17, 20, 23, 14, 20, 18, 14, 18, 20, 12, 13,
        43, -31, -28, -38, 45, 40, 39, -29, -31, -19, 36, 37, 40, -24, -18, -33, -35, -38, -32, 40, -34, 40, -38, -38, 43, -32, 33, 41, -31, -37, -34, 42,
        23, 20, 21, 20, 10, 25, 28, 20, 21, 27, 24, 23, 15, 19, 18, 18, 21, 16, 21, 24, 23, 27, 16, 17, 22, 22, 29, 24, 21, 10, 20, 27,
        29, 11, 16, 15, 39, 39, 41, 16, 13, 12, 43, 32, 38, 14, 9, 15, 17, 15, 14, 35, 15, 36, 19, 16, 33, 9, 36, 36, 14, 15, 9, 35,
        32, 25, 25, 24, 36, 34, 41, 24, 28, 29, 43, 38, 34, 24, 33, 23, 29, 24, 30, 37, 26, 41, 20, 25, 36, 25, 34, 36, 27, 18, 28, 34,
        29, 16, 22, 22, 33, 25, 27, 17, 19, 16, 26, 35, 38, 17, 20, 20, 20, 15, 16, 24, 23, 27, 18, 20, 32, 20, 24, 27, 15, 18, 23, 23,
        51, 22, 22, 16, 37, 32, 19, 25, 24, 24, 19, 50, 56, 22, 23, 25, 29, 23, 25, 32, 22, 17, 27, 28, 54, 23, 37, 33, 20, 21, 18, 26,
        61, 8, 4, 6, 58, 26, 30, 10, 7, 12, 39, 59, 45, 6, 15, 5, 8, 2, 8, 38, 0, 36, 5, 2, 55, 9, 34, 36, 8, -2, 12, 42,
        32, 7, 12, 14, 31, 33, 35, 10, 10, 7, 36, 41, 31, 10, 11, 5, 9, 11, 3, 40, 12, 32, 10, 15, 34, 10, 33, 32, 8, 15, 7, 37,
        3, 5, 0, -1, 4, 1, 4, 2, -2, 0, -5, 5, 2, 4, 0, 2, 2, 3, -4, 3, 5, 5, -1, 2, -4, 2, 5, 2, 3, -4, 0, 2,
        -5, 3, -1, 4, -6, -1, -5, -1, -5, 4, 1, -2, -2, -3, 4, 1, 2, 5, -5, 2, -3, -1, 0, 1, 1, 1, -1, 0, 1, -5, -2, 4,
        3, -2, 0, 5, 3, 5, 2, -3, 5, -4, -1, 0, 0, 0, 1, 5, -1, -6, 4, -2, -3, -4, 3, -4, -4, 5, 3, 2, 5, 3, 4, 5,
        -5, 2, -5, 0, -4, -3, 5, -4, 1, 0, 3, 3, 0, -2, 3, -4, 0, 5, 0, -1, -4, 5, 2, -1, 5, -4, -2, 1, 5, -5, -5, 0,
        -1, -1, 2, 3, 0, 2, 2, 2, -5, 5, -3, 4, -4, -1, -3, -2, 3, 3, -4, -3, -3, 5, -2, -5, 4, -3, 2, -2, 3, -5, -1, -5,
        -1, -5, -3, -2, -2, -3, 1, 1, -1, 2, 4, 1, 2, -4, 1, 5, -2, 0, 1, -5, 3, -3, -4, 4, 3, 5, -2, -3, -4, 5, -4, 4,
        0, 0, 0, -5, -4, -2, 3, -2, 3, -1, 1, 5, -1, 5, -4, 1, -1, -4, 1, -1, -4, 3, -3, 2, -1, 6, 1, 1, -5, 2, 0, 3,
        5, -2, 1, 1, 0, 1, 1, -5, 1, 5, -2, -6, -1, -2, -1, 1, 5, -4, 4, 3, -3, 3, 1, 1, -1, -2, 4, 1, 5, 1, 4, 3,
        -7, 33, 39, 34, -5, -16, -14, 33, 36, 40, -14, -11, 7, 33, 37, 35, 36, 35, 30, -14, 34, -14, 29, 36, -13, 38, -19, -17, 36, 29, 36, -15,
        -33, 39, 44, 41, -24, -17, -20, 43, 48, 42, -15, -43, -35, 40, 43, 45, 45, 50, 43, -27, 44, -23, 41, 43, -37, 36, -17, -18, 49, 52, 38, -22,
        -25, 47, 52, 49, -12, -21, -15, 53, 51, 47, -12, -29, -17, 52, 47, 47, 46, 50, 49, -19, 53, -20, 51, 53, -16, 47, -17, -13, 50, 54, 45, -19,
        -2, 45, 49, 55, 3, -9, -10, 48, 53, 49, -7, 0, -7, 50, 53, 50, 53, 57, 46, -4, 52, -8, 57, 52, 4, 49, -4, -6, 50, 55, 49, -10,
        -18, 42, 44, 53, -22, -11, -10, 44, 49, 42, -15, -15, -8, 44, 49, 44, 48, 43, 50, -14, 47, -13, 46, 49, -15, 45, -10, -15, 43, 48, 47, -12,
        -44, 38, 36, 45, -38, -38, -30, 38, 34, 34, -32, -45, -56, 38, 34, 40, 43, 40, 37, -37, 37, -36, 42, 40, -42, 34, -38, -37, 36, 45, 43, -36,
        -51, 41, 42, 42, -51, -32, -32, 43, 39, 43, -37, -51, -56, 39, 38, 44, 45, 44, 37, -39, 41, -35, 48, 40, -56, 41, -34, -39, 38, 47, 45, -34,
        -21, 50, 59, 54, -19, -23, -19, 53, 54, 48, -20, -14, -8, 55, 50, 52, 53, 54, 52, -21, 60, -18, 57, 57, -19, 58, -24, -23, 48, 52, 55, -20,
        5, 47, 52, 57, 10, 21, 12, 56, 53, 47, 18, 5, 5, 53, 52, 51, 53, 56, 52, 11, 50, 15, 55, 58, 3, 53, 19, 17, 52, 59, 48, 14,
        -3, 47, 46, 46, -8, -15, -13, 48, 45, 46, -8, -11, -14, 46, 52, 43, 48, 48, 45, -8, 48, -14, 44, 46, -1, 47, -12, -6, 50, 48, 45, -8,
        3, 45, 51, 54, -6, 1, -7, 50, 50, 49, -6, -4, -6, 53, 50, 52, 51, 51, 50, 0, 47, -7, 51, 51, 4, 45, -3, 4, 49, 52, 55, -2,
        -7, 53, 56, 50, -15, -12, -9, 55, 58, 55, -11, 7, 20, 58, 52, 56, 54, 53, 56, -11, 54, -13, 56, 59, -14, 57, -12, -14, 55, 55, 53, -11,
        1, 59, 69, 64, -2, 8, 5, 66, 69, 63, 9, -9, -14, 63, 63, 64, 63, 63, 62, 4, 69, 7, 65, 65, -6, 64, 6, 5, 64, 63, 60, 4,
        16, 65, 61, 70, 33, 2, -2, 64, 62, 65, 10, 26, 55, 66, 58, 67, 62, 68, 62, 11, 61, 4, 68, 63, 20, 62, 4, 8, 65, 63, 63, 7,
        -37, 44, 47, 47, -19, -19, -14, 45, 48, 44, -12, -48, -39, 47, 41, 44, 43, 49, 45, -21, 49, -15, 56, 48, -41, 43, -21, -22, 45, 51, 51, -20,
        -4, 61, 68, 60, -11, 4, 2, 62, 61, 63, 2, -12, -24, 61, 63, 62, 62, 66, 63, -5, 68, 1, 68, 61, -2, 63, 4, 3, 66, 59, 67, 0,
        23, 54, 60, 58, 20, 31, 23, 58, 56, 60, 26, 19, 19, 58, 57, 59, 57, 56, 58, 26, 54, 23, 56, 56, 19, 56, 31, 25, 55, 55, 60, 22,
        11, 60, 63, 63, 3, 5, 3, 60, 60, 58, 1, 19, 12, 61, 56, 62, 60, 61, 55, 6, 60, 6, 62, 60, 9, 61, 5, 5, 61, 62, 61, 4,
        -16, 43, 43, 41, -28, -29, -25, 46, 44, 41, -29, -15, -10, 49, 47, 41, 44, 42, 46, -20, 43, -24, 35, 44, -13, 44, -29, -30, 42, 38, 45, -28,
        -7, 60, 62, 63, 1, 2, -9, 62, 68, 60, 5, -23, -11, 64, 56, 64, 62, 67, 58, -13, 65, -1, 69, 66, -14, 67, 1, -5, 63, 70, 59, -4,
        -40, 45, 52, 52, -31, -24, -18, 55, 52, 42, -25, -30, -38, 53, 41, 48, 49, 52, 47, -31, 56, -23, 57, 51, -40, 49, -27, -23, 44, 56, 48, -26,
        -15, 40, 41, 45, -16, -10, -6, 44, 39, 45, -11, -18, -26, 45, 38, 46, 41, 45, 39, -10, 45, -13, 42, 42, -19, 39, -13, -8, 41, 42, 49, -12,
        12, 70, 68, 71, 2, 7, -5, 69, 71, 66, -4, 11, -4, 68, 66, 71, 68, 73, 65, 6, 69, -2, 71, 69, 6, 69, 10, 10, 67, 69, 70, 0,
        -2, 62, 65, 60, -5, -6, -4, 59, 62, 62, -8, 3, 4, 62, 59, 63, 59, 56, 62, 0, 66, -3, 61, 59, 3, 60, -5, -5, 59, 62, 57, -7,
        16, 48, 44, 29, 15, 4, 6, 48, 41, 56, 8, 19, 8, 47, 61, 51, 52, 48, 51, 5, 44, 1, 35, 42, 24, 50, 11, 10, 59, 30, 56, 10,
        -18, 34, 38, 38, -19, -10, -9, 43, 39, 34, -4, -22, -20, 41, 43, 35, 36, 37, 37, -14, 41, -9, 27, 35, -18, 40, -12, -13, 37, 35, 32, -11,
        -1, 62, 58, 65, -1, -13, -8, 65, 60, 57, -6, -4, -6, 59, 55, 61, 56, 59, 59, -16, 60, -8, 63, 67, -7, 64, -13, -14, 58, 64, 66, -4,
        -18, 60, 67, 71, -11, -11, -9, 70, 65, 63, -8, -19, -23, 66, 65, 65, 63, 65, 65, -12, 70, -7, 68, 70, -19, 65, -9, -8, 66, 66, 62, -8,
        -27, 63, 58, 56, -24, -14, -15, 55, 60, 63, -17, -28, -37, 58, 55, 63, 60, 63, 58, -14, 57, -15, 59, 59, -27, 57, -19, -17, 58, 63, 60, -14,
        -17, 56, 59, 55, -27, -9, -10, 51, 54, 55, -11, -24, -23, 58, 54, 53, 54, 56, 52, -20, 56, -13, 58, 53, -16, 51, -8, -13, 50, 61, 55, -10,
        -28, 51, 50, 54, -27, -24, -24, 51, 44, 56, -22, -36, -35, 51, 46, 52, 51, 50, 49, -26, 50, -20, 51, 50, -32, 49, -25, -28, 43, 57, 50, -21,
        -1, 69, 72, 69, 3, 4, -2, 72, 74, 68, -1, 4, -1, 75, 68, 76, 73, 73, 73, 4, 74, 0, 59, 71, -1, 74, 5, 3, 72, 66, 72, 4,
        -15, 36, 37, 43, -16, -11, -15, 46, 43, 39, -13, -9, -9, 42, 42, 39, 43, 40, 39, -23, 37, -17, 48, 39, -15, 44, -18, -15, 41, 43, 47, -17,
        -21, 30, 43, 39, -22, -19, -14, 39, 35, 34, -12, -23, -27, 38, 37, 33, 38, 34, 33, -18, 37, -16, 40, 41, -24, 34, -22, -19, 36, 36, 39, -21,
        -8, 49, 45, 46, -9, -14, -16, 41, 43, 47, -5, -26, -22, 45, 39, 43, 39, 42, 42, -11, 47, -13, 48, 45, -11, 47, -19, -17, 41, 47, 46, -15,
        -10, 71, 74, 77, -3, -7, -3, 78, 71, 75, 0, -12, -11, 80, 69, 76, 79, 84, 77, -5, 85, 1, 86, 83, -13, 78, -3, -9, 76, 82, 77, -4,
        -25, 73, 72, 68, -30, -11, -23, 70, 76, 72, -29, -35, -45, 78, 66, 75, 73, 72, 73, -12, 71, -24, 72, 72, -27, 69, -10, -16, 66, 72, 72, -20,
        -54, 59, 54, 55, -57, -51, -48, 57, 52, 57, -51, -52, -59, 59, 55, 58, 54, 56, 52, -54, 54, -48, 63, 58, -56, 53, -54, -56, 54, 58, 60, -52,
        -24, 59, 58, 55, -29, -16, -17, 60, 59, 52, -14, -26, -25, 56, 53, 57, 58, 57, 56, -21, 53, -14, 52, 55, -29, 61, -21, -22, 57, 63, 60, -16,
        -39, 52, 47, 52, -42, -40, -39, 54, 53, 46, -37, -45, -50, 51, 44, 51, 51, 47, 48, -39, 56, -33, 54, 51, -47, 53, -32, -40, 46, 57, 46, -34,
        -18, 61, 57, 54, -26, -27, -34, 62, 63, 58, -30, -25, -24, 56, 49, 56, 61, 62, 50, -31, 54, -29, 59, 62, -23, 57, -30, -27, 57, 56, 57, -33,
        -67, 69, 88, 102, -62, -59, -56, 83, 85, 69, -50, -73, -65, 77, 67, 79, 74, 99, 69, -61, 86, -52, 95, 91, -70, 77, -64, -59, 78, 100, 83, -60,
        -74, 65, 69, 83, -68, -58, -62, 71, 65, 62, -64, -72, -65, 74, 69, 74, 71, 75, 63, -72, 76, -61, 77, 78, -73, 65, -62, -70, 69, 79, 74, -67,
        -107, 104, 113, 116, -109, -109, -106, 113, 111, 104, -105, -111, -104, 109, 97, 111, 110, 109, 111, -103, 110, -99, 112, 114, -105, 107, -104, -103, 98, 117, 108, -101,
        -78, 80, 90, 92, -78, -78, -78, 88, 80, 84, -67, -79, -84, 83, 77, 87, 90, 88, 73, -80, 84, -79, 85, 92, -78, 80, -78, -81, 80, 87, 90, -75,
        -57, 85, 79, 78, -71, -74, -60, 79, 82, 78, -73, -52, -67, 78, 77, 76, 79, 72, 85, -62, 80, -68, 72, 76, -56, 78, -67, -70, 82, 80, 76, -67,
        -32, 72, 78, 79, -3, -19, -22, 87, 79, 70, -12, -25, -5, 78, 63, 76, 72, 86, 79, -21, 74, -21, 83, 83, -25, 74, -23, -19, 74, 85, 75, -17,
        -26, 52, 52, 42, -17, -21, -22, 52, 46, 50, -26, -9, -8, 53, 40, 52, 55, 59, 52, -15, 59, -22, 51, 52, -27, 61, -23, -20, 52, 50, 54, -19,
        1, 4, 4, -2, -1, 3, 2, 3, 1, -3, -5, -2, 1, -5, 0, -1, -5, -4, -5, -3, -4, 4, -5, -3, 0, 4, 1, -5, 4, 2, 2, 0,
        1, -4, 4, -1, -5, -3, -1, 4, 5, 2, 4, 4, 4, 5, 5, 1, -5, 2, -5, 4, 1, -5, -4, 1, -4, -1, -4, 5, 5, 0, 2, -1,
        -5, -4, -5, 0, 3, 1, 1, 5, -3, 5, -2, -6, 2, 3, -4, 0, -6, 4, 5, 5, 3, 3, -3, 3, -5, -5, -5, -1, 1, -2, -3, -2,
        -5, 3, 1, 2, -3, -4, 3, 1, -2, 4, -4, -4, 2, -2, -5, 0, 3, 1, -1, 4, -4, 0, 1, 2, -4, -4, 2, 0, 5, 4, -3, 4,
        3, -3, 1, -4, -2, -2, 4, -4, -3, 4, 4, -1, -3, 2, 1, -5, -5, -3, 4, -1, -4, -5, -1, -3, -3, -3, -2, 4, 2, -1, 0, 2,
        5, -2, 2, -3, 0, -5, 4, 4, -1, 3, 3, 3, -2, 5, 5, 2, -3, 3, 5, -3, -1, 1, 0, 4, -5, 4, 0, -4, 6, 3, 3, -5,
        5, 0, 5, 0, -1, 3, 5, -1, -3, -1, 4, 0, 5, 1, 3, 0, 2, -5, 0, -2, -5, 2, -2, -3, -5, -5, 2, 1, 5, -2, -4, 0,
        -1, 5, -4, 5, 2, 3, -5, 2, -1, 5, -1, -5, 4, -5, -3, 1, -2, 3, -1, 5, 2, 4, 0, 2, 5, 3, -3, 0, -2, -4, 1, -5,
        -99, 90, 96, 103, -83, -90, -88, 101, 99, 91, -79, -98, -99, 93, 91, 95, 100, 104, 86, -88, 100, -82, 105, 104, -99, 91, -89, -81, 96, 106, 94, -84,
        -79, 95, 101, 107, -71, -67, -71, 102, 100, 103, -70, -63, -60, 105, 100, 102, 102, 105, 102, -70, 103, -67, 106, 105, -71, 101, -69, -69, 100, 104, 103, -75,
        -43, 97, 89, 87, -47, -50, -40, 91, 103, 97, -47, -41, -26, 89, 98, 92, 93, 92, 92, -41, 94, -51, 99, 87, -43, 96, -50, -45, 99, 92, 92, -49,
        -90, 102, 109, 105, -83, -82, -83, 110, 100, 97, -83, -89, -86, 108, 101, 101, 103, 101, 104, -84, 103, -83, 110, 102, -81, 104, -76, -81, 104, 107, 108, -83,
        -64, 77, 85, 88, -68, -76, -73, 85, 78, 85, -75, -70, -78, 81, 89, 91, 82, 82, 85, -69, 79, -68, 74, 76, -62, 84, -67, -66, 85, 75, 78, -68,
        -93, 101, 109, 110, -87, -80, -90, 110, 107, 108, -83, -80, -86, 115, 110, 106, 109, 118, 108, -83, 116, -87, 113, 118, -90, 105, -87, -89, 114, 121, 118, -83,
        -90, 91, 97, 95, -78, -72, -75, 93, 93, 92, -70, -85, -91, 91, 92, 95, 91, 95, 94, -79, 94, -71, 90, 97, -89, 88, -78, -73, 98, 92, 89, -78,
        -54, 105, 110, 112, -53, -44, -40, 105, 99, 107, -42, -56, -49, 111, 99, 109, 108, 116, 101, -49, 110, -45, 106, 111, -59, 105, -44, -47, 103, 112, 105, -45,
        -42, 107, 111, 118, -49, -47, -60, 110, 114, 116, -69, -46, -48, 115, 113, 111, 115, 111, 112, -43, 115, -67, 110, 111, -42, 115, -48, -53, 115, 107, 112, -49,
        -86, 77, 86, 80, -82, -81, -79, 81, 78, 87, -80, -89, -92, 82, 83, 86, 81, 84, 76, -85, 85, -78, 79, 82, -76, 85, -73, -86, 87, 81, 79, -77,
        -104, 101, 98, 98, -100, -97, -95, 105, 102, 100, -94, -109, -103, 103, 97, 101, 105, 100, 106, -97, 100, -98, 105, 103, -99, 103, -97, -95, 100, 100, 110, -99,
        -104, 110, 114, 119, -96, -91, -90, 110, 108, 111, -93, -108, -105, 115, 101, 108, 107, 112, 104, -94, 110, -84, 107, 113, -109, 112, -94, -91, 108, 112, 109, -92,
        -96, 105, 116, 121, -89, -82, -85, 121, 111, 109, -79, -101, -103, 113, 104, 116, 114, 116, 109, -85, 122, -80, 126, 120, -99, 115, -85, -87, 115, 130, 116, -83,
        -104, 80, 81, 80, -105, -111, -118, 87, 84, 87, -113, -83, -75, 87, 87, 83, 83, 80, 89, -103, 73, -114, 64, 85, -102, 76, -107, -108, 88, 59, 77, -111,
        -109, 77, 86, 84, -98, -93, -93, 88, 84, 78, -94, -115, -117, 87, 91, 87, 85, 80, 86, -101, 86, -97, 60, 87, -113, 81, -97, -104, 83, 73, 89, -95,
        -67, 101, 103, 107, -92, -96, -92, 98, 105, 95, -90, -64, -58, 108, 97, 101, 107, 105, 102, -93, 102, -91, 110, 104, -63, 97, -92, -91, 103, 112, 107, -95,
        -65, 93, 106, 114, -71, -77, -82, 102, 102, 98, -75, -74, -75, 99, 98, 102, 105, 103, 102, -83, 107, -73, 102, 104, -85, 97, -79, -77, 100, 107, 99, -79,
        -103, 116, 123, 127, -101, -96, -94, 121, 121, 122, -97, -96, -102, 118, 118, 123, 125, 122, 113, -91, 124, -85, 122, 125, -102, 118, -99, -90, 119, 124, 125, -95,
        -101, 108, 113, 121, -97, -92, -90, 112, 114, 108, -89, -99, -107, 114, 112, 116, 112, 114, 110, -97, 114, -90, 116, 120, -100, 113, -90, -90, 111, 117, 113, -95,
        -80, 115, 118, 126, -75, -75, -77, 119, 118, 121, -78, -81, -84, 117, 108, 119, 120, 120, 113, -80, 122, -75, 122, 122, -82, 114, -81, -78, 116, 132, 120, -78,
        -121, 107, 113, 115, -111, -106, -114, 110, 106, 102, -106, -128, -120, 110, 104, 106, 109, 109, 108, -116, 113, -108, 116, 117, -126, 107, -111, -109, 105, 122, 111, -108,
        -91, 115, 119, 115, -87, -80, -84, 113, 113, 107, -88, -90, -87, 120, 114, 113, 110, 115, 112, -79, 121, -86, 124, 118, -94, 116, -80, -82, 117, 119, 116, -87,
        -118, 101, 116, 109, -95, -88, -84, 115, 106, 104, -90, -116, -109, 109, 106, 113, 105, 112, 107, -92, 110, -86, 114, 111, -119, 109, -94, -93, 109, 110, 110, -85,
        -85, 100, 102, 103, -82, -79, -86, 98, 97, 101, -79, -78, -70, 98, 98, 101, 101, 100, 102, -79, 103, -79, 106, 98, -78, 101, -87, -82, 101, 96, 101, -86,
        -96, 89, 92, 93, -87, -93, -83, 94, 90, 87, -81, -109, -93, 99, 89, 93, 93, 92, 90, -96, 98, -93, 99, 101, -96, 96, -84, -86, 88, 103, 94, -89,
        -96, 81, 87, 103, -107, -93, -89, 95, 90, 88, -93, -101, -97, 91, 84, 90, 87, 93, 85, -94, 101, -85, 101, 91, -98, 83, -96, -92, 84, 105, 82, -85,
        -83, 117, 116, 114, -89, -89, -86, 118, 111, 110, -88, -84, -91, 115, 109, 117, 111, 118, 111, -89, 118, -86, 114, 116, -83, 120, -88, -89, 118, 114, 119, -86,
        -102, 91, 100, 125, -96, -91, -94, 115, 113, 93, -79, -102, -99, 117, 107, 118, 115, 131, 108, -95, 103, -90, 126, 124, -103, 94, -94, -94, 116, 133, 102, -90,
        -109, 109, 119, 116, -106, -98, -95, 117, 117, 117, -95, -113, -113, 118, 110, 120, 113, 119, 115, -105, 121, -100, 123, 124, -112, 111, -104, -106, 117, 118, 121, -100,
        -82, 125, 128, 139, -82, -83, -84, 130, 120, 126, -82, -92, -94, 127, 123, 131, 123, 129, 121, -84, 130, -81, 131, 127, -80, 124, -86, -83, 128, 132, 131, -78,
        -108, 107, 112, 126, -113, -112, -111, 110, 122, 112, -108, -106, -109, 121, 112, 118, 113, 115, 111, -112, 120, -114, 128, 115, -113, 109, -115, -109, 118, 125, 106, -119,
        -77, 95, 106, 102, -65, -74, -66, 105, 94, 96, -65, -80, -77, 104, 106, 100, 103, 98, 106, -66, 100, -67, 94, 100, -75, 108, -74, -71, 101, 106, 103, -74,
        -88, 95, 94, 94, -71, -88, -83, 95, 91, 100, -81, -87, -53, 94, 97, 95, 94, 96, 97, -90, 97, -88, 97, 92, -80, 97, -77, -81, 95, 99, 94, -89,
        -88, 105, 113, 118, -87, -86, -87, 112, 117, 112, -82, -96, -89, 107, 110, 111, 118, 116, 110, -85, 117, -80, 118, 122, -90, 111, -85, -79, 117, 122, 113, -84,
        -123, 117, 122, 123, -110, -110, -106, 128, 117, 114, -110, -124, -119, 123, 119, 124, 121, 128, 114, -110, 133, -102, 129, 126, -122, 121, -112, -107, 115, 127, 118, -111,
        -103, 121, 132, 130, -78, -89, -92, 132, 132, 133, -75, -85, -80, 132, 131, 133, 133, 133, 128, -85, 128, -77, 131, 135, -93, 126, -85, -75, 125, 135, 132, -85,
        -101, 121, 129, 127, -98, -93, -97, 128, 120, 124, -93, -105, -97, 128, 123, 128, 123, 127, 119, -96, 136, -97, 133, 128, -101, 120, -94, -95, 122, 128, 122, -93,
        -90, 117, 110, 107, -94, -88, -93, 112, 118, 123, -87, -98, -102, 115, 114, 110, 115, 112, 116, -95, 109, -89, 114, 107, -85, 120, -91, -91, 120, 114, 112, -88,
        -100, 90, 101, 101, -109, -98, -97, 99, 96, 97, -100, -106, -125, 94, 87, 99, 94, 100, 91, -101, 101, -97, 100, 103, -113, 92, -96, -95, 95, 106, 96, -101,
        -79, 102, 101, 101, -86, -81, -77, 105, 104, 99, -80, -85, -76, 105, 112, 104, 104, 103, 104, -80, 102, -81, 105, 105, -78, 109, -78, -80, 107, 108, 93, -77,
        -69, 90, 88, 90, -49, -49, -35, 94, 93, 100, -41, -87, -74, 97, 93, 97, 93, 101, 94, -41, 94, -40, 97, 93, -68, 90, -41, -38, 90, 97, 93, -40,
        -92, 111, 120, 116, -90, -89, -92, 121, 112, 112, -88, -95, -91, 112, 118, 116, 116, 117, 108, -96, 120, -87, 113, 123, -90, 116, -85, -86, 112, 121, 116, -90,
        -90, 93, 106, 112, -97, -92, -96, 110, 107, 103, -90, -96, -94, 101, 106, 106, 106, 103, 107, -92, 110, -88, 114, 112, -94, 108, -95, -88, 107, 116, 104, -90,
        -90, 121, 124, 130, -79, -74, -73, 125, 121, 117, -74, -96, -80, 125, 122, 127, 131, 129, 124, -88, 127, -75, 132, 124, -95, 123, -82, -79, 125, 128, 128, -80,
        -117, 121, 114, 112, -122, -114, -116, 113, 113, 120, -115, -127, -121, 110, 118, 119, 116, 120, 122, -116, 112, -115, 116, 111, -120, 118, -110, -114, 114, 119, 114, -111,
        -90, 133, 130, 124, -92, -84, -86, 126, 127, 126, -85, -98, -96, 127, 135, 125, 123, 132, 128, -85, 134, -86, 131, 131, -95, 129, -87, -84, 132, 130, 132, -87,
        -96, 121, 126, 125, -104, -94, -96, 125, 123, 122, -101, -94, -97, 123, 117, 125, 119, 127, 119, -98, 122, -95, 124, 124, -95, 120, -96, -92, 121, 127, 122, -97,
        -90, 73, 74, 87, -89, -75, -83, 74, 77, 72, -71, -98, -97, 73, 73, 81, 76, 78, 68, -79, 82, -77, 81, 85, -92, 76, -87, -73, 75, 80, 83, -81,
        -79, 85, 80, 89, -69, -70, -63, 75, 77, 81, -69, -76, -61, 88, 80, 84, 89, 82, 87, -73, 88, -67, 82, 85, -77, 77, -72, -71, 80, 79, 82, -71,
        -9, 118, 121, 124, 21, -58, -73, 131, 123, 127, -42, -21, 39, 126, 125, 121, 128, 128, 118, -60, 120, -52, 127, 128, -49, 122, -47, -56, 121, 129, 122, -53,
        -105, 103, 102, 101, -95, -96, -90, 101, 106, 102, -91, -107, -108, 100, 102, 101, 102, 107, 104, -100, 106, -87, 108, 105, -103, 103, -95, -94, 106, 114, 107, -99,
        -94, 132, 135, 140, -93, -86, -88, 140, 137, 135, -83, -97, -103, 136, 136, 140, 135, 138, 131, -91, 143, -86, 140, 140, -96, 134, -88, -83, 133, 140, 140, -89,
        -104, 102, 112, 113, -105, -103, -105, 116, 111, 107, -103, -103, -102, 118, 105, 116, 117, 117, 106, -100, 114, -96, 118, 113, -108, 105, -98, -97, 109, 113, 109, -105,
        -67, 116, 118, 117, -78, -69, -72, 117, 118, 116, -78, -64, -72, 120, 117, 113, 124, 120, 118, -72, 111, -81, 118, 116, -55, 113, -75, -84, 124, 128, 112, -76,
        -107, 119, 118, 124, -100, -107, -107, 121, 114, 120, -107, -108, -100, 115, 122, 122, 126, 112, 119, -114, 115, -101, 121, 116, -109, 121, -107, -105, 117, 122, 119, -103,
        -83, 101, 108, 111, -87, -81, -75, 107, 102, 98, -79, -79, -90, 99, 97, 104, 99, 108, 100, -84, 108, -80, 106, 109, -85, 103, -81, -75, 101, 110, 104, -81,
        -81, 116, 127, 131, -86, -82, -88, 128, 122, 122, -82, -76, -87, 123, 116, 128, 127, 127, 120, -86, 130, -87, 128, 131, -78, 119, -83, -81, 127, 127, 125, -89,
        -88, 96, 99, 102, -93, -86, -79, 99, 95, 98, -83, -94, -107, 101, 94, 94, 96, 101, 100, -90, 103, -78, 101, 97, -97, 91, -92, -92, 100, 104, 101, -87,
        -59, 71, 74, 68, -61, -62, -53, 77, 71, 76, -64, -47, -45, 69, 82, 75, 77, 71, 77, -62, 71, -60, 66, 73, -58, 76, -70, -61, 82, 70, 67, -61,
        -72, 105, 108, 100, -78, -83, -84, 104, 101, 106, -88, -81, -76, 110, 105, 103, 110, 103, 111, -83, 109, -74, 106, 104, -82, 110, -81, -78, 100, 105, 109, -78,
        -114, 86, 96, 97, -108, -107, -104, 100, 93, 89, -106, -112, -121, 92, 94, 94, 95, 99, 90, -113, 84, -107, 84, 101, -110, 86, -113, -111, 82, 96, 87, -109,
        -134, 129, 143, 144, -135, -130, -129, 142, 144, 131, -129, -137, -137, 146, 135, 139, 146, 147, 134, -124, 143, -132, 148, 152, -134, 138, -132, -127, 138, 152, 146, -122,
        -56, 111, 91, 96, -65, -61, -57, 102, 121, 106, -70, -60, -52, 100, 97, 105, 105, 99, 109, -59, 92, -62, 105, 91, -56, 111, -53, -57, 100, 103, 104, -62,
        -112, 133, 140, 147, -93, -83, -78, 137, 141, 132, -80, -121, -111, 142, 130, 133, 138, 139, 131, -95, 146, -85, 149, 145, -117, 134, -89, -85, 129, 142, 142, -83,
        -91, 116, 114, 120, -80, -80, -80, 114, 109, 114, -74, -88, -93, 117, 115, 112, 114, 115, 114, -79, 109, -81, 110, 115, -86, 111, -78, -82, 117, 106, 121, -83,
        -87, 96, 98, 98, -87, -92, -86, 95, 104, 104, -88, -89, -80, 95, 96, 99, 92, 98, 96, -90, 98, -83, 96, 99, -84, 99, -93, -90, 105, 99, 98, -89,
        -93, 127, 126, 124, -90, -82, -81, 126, 126, 125, -83, -92, -88, 129, 122, 125, 129, 127, 121, -85, 130, -83, 133, 126, -94, 128, -85, -82, 124, 134, 131, -82,
        -118, 111, 104, 106, -123, -111, -105, 107, 105, 114, -119, -103, -111, 114, 106, 104, 106, 107, 109, -118, 105, -112, 108, 111, -112, 103, -117, -107, 106, 114, 109, -109,
        -87, 118, 118, 128, -91, -86, -91, 121, 125, 111, -79, -77, -87, 115, 126, 122, 124, 116, 114, -87, 122, -86, 120, 117, -89, 110, -93, -91, 115, 123, 116, -84,
        -81, 118, 117, 122, -75, -83, -81, 121, 120, 118, -83, -69, -67, 121, 118, 121, 119, 123, 114, -80, 120, -85, 120, 117, -77, 121, -83, -85, 120, 121, 122, -82,
        -98, 91, 96, 95, -91, -85, -84, 97, 88, 90, -83, -97, -104, 94, 87, 91, 92, 96, 92, -91, 88, -87, 101, 88, -100, 93, -84, -83, 93, 99, 91, -89,
        -72, 91, 93, 86, -71, -49, -61, 87, 93, 91, -52, -72, -65, 88, 89, 94, 92, 93, 87, -71, 86, -59, 94, 92, -75, 93, -68, -58, 95, 89, 94, -53,
        -29, 76, 84, 79, -28, -35, -32, 85, 78, 81, -29, -39, -38, 86, 82, 79, 81, 87, 81, -34, 85, -28, 85, 81, -35, 84, -36, -32, 79, 83, 79, -35,
        -94, 123, 134, 132, -90, -92, -93, 133, 127, 129, -89, -99, -102, 129, 127, 134, 128, 133, 122, -92, 132, -91, 134, 131, -101, 126, -90, -85, 131, 132, 137, -88,
        -108, 125, 127, 129, -113, -107, -110, 123, 132, 122, -104, -116, -104, 125, 131, 127, 119, 128, 123, -105, 129, -106, 125, 129, -107, 123, -112, -108, 127, 127, 124, -104,
        -107, 121, 128, 129, -96, -99, -93, 125, 125, 119, -91, -114, -102, 130, 123, 128, 121, 119, 121, -102, 128, -98, 128, 131, -113, 126, -102, -95, 120, 132, 121, -104,
        -88, 109, 114, 121, -97, -105, -100, 120, 119, 112, -101, -73, -74, 119, 110, 116, 119, 120, 112, -90, 113, -96, 118, 120, -90, 110, -100, -96, 118, 114, 114, -100,
        -110, 122, 117, 124, -102, -103, -98, 120, 122, 115, -103, -93, -96, 121, 114, 115, 119, 119, 121, -104, 126, -97, 121, 130, -99, 118, -110, -101, 118, 120, 125, -98,
        -94, 116, 122, 121, -87, -91, -84, 116, 117, 123, -92, -92, -96, 118, 113, 118, 122, 119, 115, -84, 117, -90, 122, 122, -95, 117, -95, -94, 119, 123, 122, -89,
        -103, 93, 99, 112, -102, -98, -94, 104, 95, 103, -97, -103, -100, 107, 95, 107, 100, 108, 102, -102, 103, -101, 110, 108, -107, 101, -96, -99, 103, 110, 107, -94,
        -89, 124, 129, 136, -85, -82, -79, 129, 126, 128, -75, -89, -97, 125, 124, 126, 129, 132, 125, -89, 129, -75, 135, 128, -85, 127, -80, -79, 124, 136, 129, -80,
        -114, 113, 129, 149, -119, -109, -106, 131, 135, 118, -104, -117, -113, 129, 107, 124, 117, 147, 113, -108, 132, -105, 148, 140, -114, 124, -104, -102, 132, 149, 116, -112,
        -95, 125, 121, 128, -87, -116, -108, 127, 118, 131, -103, -91, -96, 123, 124, 135, 132, 130, 122, -102, 126, -107, 126, 134, -78, 123, -117, -101, 136, 121, 136, -106,
        -107, 106, 118, 117, -104, -105, -107, 118, 118, 114, -115, -108, -110, 120, 112, 121, 113, 117, 110, -97, 118, -110, 118, 121, -104, 113, -100, -104, 118, 120, 115, -109,
        -114, 124, 125, 126, -106, -102, -97, 122, 124, 120, -101, -109, -112, 125, 118, 124, 119, 126, 119, -105, 126, -100, 130, 126, -115, 122, -110, -106, 119, 131, 120, -103,
        -80, 119, 119, 113, -80, -76, -80, 120, 122, 117, -80, -87, -76, 115, 114, 113, 120, 116, 116, -84, 119, -82, 117, 116, -71, 117, -78, -78, 116, 119, 121, -76,
        -92, 131, 131, 133, -91, -103, -104, 128, 131, 127, -98, -87, -93, 133, 136, 138, 132, 129, 136, -95, 132, -101, 133, 132, -94, 133, -102, -88, 135, 135, 128, -96,
        -100, 106, 117, 116, -79, -78, -82, 110, 109, 107, -75, -90, -74, 111, 107, 111, 115, 115, 105, -85, 119, -81, 114, 111, -93, 114, -77, -74, 114, 120, 108, -86,
        -75, 122, 119, 112, -94, -88, -98, 115, 110, 116, -106, -76, -84, 109, 112, 115, 113, 112, 116, -89, 121, -93, 119, 110, -81, 113, -94, -98, 117, 114, 114, -95,
        -101, 136, 145, 148, -78, -98, -90, 138, 136, 136, -87, -100, -81, 140, 134, 139, 141, 137, 137, -94, 140, -90, 145, 145, -87, 137, -95, -90, 136, 150, 143, -95,
        -107, 106, 114, 118, -107, -94, -102, 116, 115, 109, -104, -117, -124, 115, 112, 115, 112, 118, 111, -101, 110, -103, 112, 117, -111, 104, -94, -106, 114, 116, 119, -104,
        -94, 126, 130, 129, -100, -102, -97, 131, 132, 118, -106, -88, -80, 134, 128, 131, 128, 131, 124, -103, 124, -101, 136, 132, -83, 128, -104, -101, 132, 133, 128, -98,
        -113, 102, 107, 107, -118, -112, -111, 104, 100, 99, -114, -118, -123, 110, 100, 105, 100, 101, 107, -113, 100, -120, 96, 101, -113, 106, -111, -115, 101, 99, 103, -113,
        -115, 122, 125, 134, -110, -108, -111, 124, 124, 120, -103, -120, -123, 124, 119, 128, 123, 127, 119, -108, 133, -106, 130, 125, -111, 124, -105, -104, 123, 132, 129, -108,
        -106, 95, 104, 101, -110, -105, -107, 101, 98, 97, -103, -114, -111, 100, 99, 101, 99, 104, 98, -102, 102, -108, 101, 103, -110, 97, -112, -108, 96, 99, 102, -112,
        -79, 96, 96, 96, -92, -97, -101, 97, 99, 92, -99, -54, -60, 96, 102, 94, 95, 97, 103, -88, 102, -104, 96, 98, -83, 97, -98, -99, 101, 90, 96, -98,
        -98, 115, 118, 121, -88, -93, -88, 117, 123, 114, -89, -96, -69, 121, 119, 119, 117, 126, 115, -92, 125, -86, 122, 120, -97, 119, -100, -95, 117, 126, 118, -93,
        -97, 126, 126, 123, -103, -103, -93, 126, 121, 119, -107, -107, -103, 123, 120, 129, 127, 120, 124, -101, 128, -102, 121, 122, -100, 118, -102, -106, 125, 122, 123, -101,
        -103, 125, 126, 129, -96, -91, -94, 125, 130, 122, -94, -105, -95, 131, 123, 130, 123, 125, 120, -99, 125, -96, 127, 130, -90, 121, -98, -96, 128, 131, 126, -94,
        -64, 135, 133, 128, -71, -66, -72, 138, 141, 133, -68, -63, -63, 141, 127, 137, 137, 135, 135, -66, 136, -67, 135, 133, -67, 139, -67, -72, 134, 135, 146, -72,
        -138, 135, 139, 140, -133, -127, -126, 141, 140, 143, -125, -141, -140, 137, 141, 144, 141, 147, 141, -133, 144, -121, 146, 140, -139, 140, -120, -122, 145, 144, 144, -125,
        -96, 100, 119, 116, -89, -83, -81, 109, 109, 106, -83, -98, -98, 112, 108, 113, 111, 114, 107, -89, 120, -77, 106, 117, -98, 110, -88, -88, 113, 118, 111, -83,
        -123, 115, 125, 130, -119, -110, -111, 125, 117, 117, -112, -133, -134, 119, 111, 116, 120, 127, 115, -113, 122, -107, 123, 125, -129, 119, -115, -107, 119, 125, 120, -109,
        -77, 130, 131, 126, -78, -80, -80, 128, 130, 121, -75, -80, -84, 134, 124, 127, 132, 131, 122, -81, 129, -79, 136, 132, -84, 129, -82, -78, 121, 131, 125, -78,
        -110, 105, 112, 121, -109, -97, -92, 119, 112, 112, -100, -117, -117, 116, 114, 111, 113, 116, 106, -105, 119, -100, 117, 117, -106, 114, -101, -95, 111, 123, 119, -102,
        -71, 118, 136, 138, -78, -73, -75, 133, 130, 123, -71, -71, -83, 132, 115, 123, 121, 133, 123, -74, 135, -70, 140, 133, -74, 126, -77, -72, 127, 140, 134, -77,
        -124, 118, 112, 102, -124, -122, -127, 116, 115, 112, -141, -127, -117, 109, 114, 116, 120, 109, 112, -125, 120, -138, 117, 119, -129, 115, -117, -122, 110, 117, 112, -125,
        -133, 132, 136, 138, -127, -123, -126, 130, 138, 133, -126, -139, -135, 132, 133, 133, 134, 134, 135, -126, 136, -128, 145, 133, -135, 137, -125, -129, 135, 130, 139, -132,
        -93, 132, 143, 143, -91, -89, -87, 137, 139, 134, -86, -93, -92, 140, 129, 135, 138, 138, 132, -91, 140, -85, 144, 147, -98, 135, -96, -96, 132, 149, 141, -90,
        -110, 118, 127, 131, -111, -99, -96, 124, 124, 119, -100, -125, -119, 122, 117, 122, 124, 127, 111, -104, 130, -101, 129, 126, -111, 123, -94, -101, 119, 124, 122, -104,
        -96, 88, 99, 105, -89, -85, -86, 99, 103, 87, -91, -97, -97, 92, 99, 101, 100, 91, 99, -92, 102, -84, 90, 101, -97, 98, -85, -91, 101, 98, 88, -95,
        -112, 128, 135, 130, -102, -91, -90, 134, 134, 133, -97, -111, -98, 132, 131, 127, 132, 138, 128, -100, 132, -98, 138, 131, -109, 132, -94, -92, 137, 132, 132, -92,
        -106, 131, 128, 133, -118, -107, -111, 133, 126, 132, -114, -116, -113, 131, 130, 134, 138, 131, 126, -105, 130, -111, 129, 138, -114, 125, -111, -105, 131, 134, 131, -107,
        -124, 120, 136, 131, -112, -108, -117, 128, 129, 120, -106, -120, -114, 131, 119, 129, 128, 130, 117, -110, 136, -110, 135, 137, -121, 125, -112, -112, 124, 134, 130, -110,
        -71, 107, 106, 108, -71, -66, -67, 102, 106, 104, -69, -75, -77, 102, 99, 103, 104, 106, 101, -73, 103, -72, 101, 108, -71, 110, -72, -73, 111, 102, 102, -67,
        -63, 112, 121, 129, -68, -70, -71, 123, 123, 121, -63, -75, -82, 115, 125, 116, 122, 119, 115, -66, 121, -66, 119, 119, -61, 121, -69, -63, 130, 121, 122, -63,
        -114, 125, 124, 133, -122, -118, -111, 123, 118, 124, -113, -119, -111, 128, 116, 123, 125, 127, 121, -113, 122, -114, 124, 122, -119, 127, -110, -112, 119, 130, 123, -116,
        -91, 103, 111, 105, -94, -82, -83, 102, 107, 102, -88, -91, -91, 99, 107, 101, 105, 108, 105, -85, 100, -78, 97, 117, -90, 97, -79, -85, 106, 106, 101, -84,
        -115, 132, 131, 133, -99, -95, -96, 131, 131, 128, -100, -98, -101, 129, 127, 126, 125, 133, 135, -101, 124, -101, 131, 124, -114, 127, -96, -99, 129, 123, 129, -102,
        -82, 104, 103, 96, -83, -82, -79, 96, 104, 104, -72, -77, -72, 101, 101, 99, 97, 102, 93, -84, 104, -70, 101, 102, -86, 106, -81, -81, 95, 95, 93, -88,
        -76, 80, 80, 86, -82, -79, -77, 84, 80, 88, -76, -73, -80, 82, 83, 82, 78, 71, 86, -80, 79, -74, 81, 79, -77, 82, -79, -74, 83, 85, 85, -83,
        -87, 136, 137, 133, -107, -106, -120, 134, 140, 131, -115, -109, -84, 139, 138, 133, 135, 147, 130, -111, 141, -107, 139, 144, -93, 144, -113, -110, 144, 142, 140, -104,
        -93, 119, 120, 119, -102, -95, -100, 117, 117, 119, -97, -89, -90, 126, 119, 120, 117, 122, 123, -104, 121, -104, 122, 125, -92, 121, -98, -108, 116, 123, 126, -104,
        -128, 100, 108, 117, -114, -119, -113, 97, 102, 100, -113, -125, -129, 104, 97, 104, 106, 112, 101, -117, 110, -111, 108, 102, -126, 99, -123, -114, 104, 108, 94, -121,
        -61, 91, 99, 109, -49, -64, -50, 94, 104, 98, -52, -68, -60, 89, 104, 101, 100, 102, 97, -65, 107, -59, 85, 100, -52, 100, -48, -47, 105, 108, 94, -51,
        -124, 108, 118, 124, -109, -105, -102, 117, 118, 113, -106, -141, -130, 122, 117, 117, 116, 122, 111, -112, 121, -99, 118, 121, -125, 117, -107, -106, 117, 119, 117, -100,
        -80, 114, 115, 104, -88, -79, -79, 114, 113, 110, -88, -73, -75, 103, 113, 115, 114, 114, 113, -90, 106, -83, 110, 106, -76, 117, -91, -91, 111, 117, 112, -87,
        -81, 121, 114, 120, -87, -89, -87, 124, 121, 117, -82, -92, -89, 119, 123, 117, 122, 119, 120, -92, 111, -93, 121, 114, -89, 124, -88, -89, 121, 121, 115, -86,
        -89, 141, 140, 141, -82, -81, -82, 138, 136, 139, -84, -84, -76, 141, 138, 139, 139, 143, 139, -85, 140, -86, 145, 139, -83, 141, -80, -87, 141, 145, 142, -85,
        -99, 131, 136, 136, -99, -93, -96, 132, 132, 134, -96, -104, -98, 137, 132, 129, 134, 141, 134, -104, 140, -93, 138, 134, -100, 132, -93, -98, 133, 135, 135, -96,
        -85, 147, 140, 148, -87, -79, -86, 140, 143, 147, -79, -92, -84, 146, 141, 145, 144, 147, 143, -84, 139, -87, 149, 140, -84, 140, -81, -81, 139, 147, 143, -82,
        -93, 146, 145, 134, -90, -84, -91, 139, 143, 145, -94, -104, -106, 146, 140, 143, 143, 145, 140, -89, 148, -94, 139, 145, -94, 148, -86, -94, 147, 137, 144, -88,
        -111, 137, 143, 146, -104, -97, -95, 142, 142, 133, -94, -111, -104, 140, 139, 134, 142, 146, 135, -104, 144, -95, 144, 147, -115, 142, -98, -102, 138, 150, 141, -97,
        -90, 140, 142, 142, -94, -93, -111, 137, 141, 145, -104, -103, -94, 144, 138, 143, 142, 144, 140, -93, 143, -100, 138, 141, -94, 144, -95, -94, 144, 138, 148, -98,
        -114, 135, 136, 140, -113, -110, -104, 133, 134, 133, -105, -116, -109, 138, 130, 135, 133, 136, 129, -110, 139, -101, 139, 140, -119, 134, -111, -113, 136, 143, 132, -108,
        -109, 139, 138, 137, -109, -110, -111, 134, 139, 136, -107, -107, -102, 136, 134, 136, 138, 141, 134, -110, 142, -104, 135, 138, -117, 139, -112, -112, 134, 141, 138, -109,
        -111, 118, 125, 132, -115, -99, -103, 122, 124, 120, -108, -123, -122, 124, 120, 122, 124, 131, 116, -108, 124, -104, 129, 128, -112, 122, -103, -105, 125, 128, 120, -106,
        -94, 130, 128, 135, -90, -92, -98, 135, 134, 134, -95, -91, -92, 137, 132, 131, 135, 137, 129, -97, 134, -96, 140, 135, -98, 134, -88, -87, 132, 138, 137, -94,
        -101, 122, 128, 132, -99, -95, -93, 131, 128, 126, -95, -100, -101, 126, 127, 128, 126, 132, 123, -92, 135, -91, 131, 128, -106, 127, -97, -94, 135, 128, 134, -99,
        -111, 117, 115, 111, -104, -97, -96, 117, 117, 113, -91, -94, -110, 118, 115, 115, 115, 123, 118, -100, 120, -93, 121, 117, -105, 115, -92, -99, 119, 117, 126, -97,
        -113, 125, 125, 124, -119, -113, -118, 129, 133, 123, -115, -111, -104, 130, 122, 125, 124, 126, 129, -117, 130, -113, 129, 122, -112, 132, -112, -116, 125, 122, 130, -113,
        -104, 141, 142, 140, -64, -98, -98, 137, 142, 141, -87, -89, -67, 139, 142, 137, 141, 135, 139, -98, 137, -95, 134, 139, -71, 136, -94, -91, 138, 140, 138, -96,
        -73, 165, 168, 169, -66, -70, -73, 169, 168, 165, -70, -78, -72, 166, 162, 165, 166, 165, 161, -70, 167, -72, 168, 167, -72, 166, -71, -63, 165, 168, 167, -65,
        -106, 142, 142, 146, -104, -96, -92, 143, 141, 137, -95, -109, -112, 143, 141, 141, 137, 144, 138, -101, 142, -93, 143, 144, -106, 142, -99, -100, 142, 145, 142, -96,
        -107, 130, 134, 132, -99, -94, -98, 128, 134, 128, -95, -120, -128, 133, 129, 131, 124, 131, 130, -101, 132, -95, 131, 135, -110, 130, -99, -102, 127, 133, 131, -94,
        -88, 142, 138, 144, -93, -90, -88, 142, 141, 141, -92, -89, -99, 144, 139, 138, 141, 139, 140, -96, 147, -91, 141, 144, -94, 141, -88, -87, 138, 139, 143, -86,
        -112, 106, 103, 102, -106, -107, -107, 107, 101, 106, -111, -117, -116, 111, 112, 109, 105, 107, 101, -107, 107, -106, 102, 106, -115, 107, -110, -110, 110, 109, 100, -108,
        -68, 129, 127, 132, -71, -67, -72, 121, 127, 126, -62, -74, -70, 122, 127, 119, 124, 120, 121, -67, 123, -74, 131, 127, -76, 123, -70, -70, 127, 124, 125, -72,
        -136, 111, 118, 124, -138, -132, -122, 117, 120, 113, -129, -131, -144, 122, 113, 122, 120, 123, 121, -130, 116, -125, 124, 125, -134, 117, -131, -131, 114, 125, 125, -135,
        -99, 134, 134, 133, -97, -92, -98, 134, 139, 141, -105, -67, -96, 126, 137, 135, 134, 137, 128, -93, 133, -98, 123, 136, -107, 132, -96, -98, 138, 138, 130, -97,
        -110, 142, 154, 154, -118, -112, -111, 150, 150, 151, -112, -115, -121, 149, 145, 147, 147, 151, 148, -108, 148, -112, 148, 152, -113, 151, -115, -115, 149, 151, 148, -111,
        -115, 134, 137, 141, -111, -104, -104, 138, 134, 131, -101, -113, -120, 138, 135, 139, 137, 138, 131, -114, 136, -105, 139, 137, -117, 133, -106, -106, 133, 138, 139, -109,
        -34, 156, 154, 155, -63, -76, -81, 153, 150, 155, -71, -38, -36, 156, 148, 156, 149, 153, 152, -59, 152, -74, 152, 153, -28, 153, -79, -68, 154, 156, 146, -66,
        -68, 147, 142, 141, -83, -81, -74, 145, 141, 142, -77, -76, -68, 145, 141, 139, 142, 132, 143, -79, 140, -75, 143, 136, -72, 141, -72, -72, 145, 131, 144, -72,
        -62, 146, 148, 159, -58, -59, -56, 154, 149, 148, -57, -60, -64, 152, 149, 153, 153, 144, 150, -62, 147, -60, 158, 148, -64, 150, -62, -56, 148, 154, 149, -65,
        -88, 93, 107, 106, -95, -95, -98, 103, 106, 99, -94, -102, -87, 96, 103, 106, 108, 108, 97, -100, 109, -93, 106, 112, -96, 100, -102, -100, 106, 113, 99, -93,
        -156, 70, 83, 124, -157, -148, -152, 120, 117, 76, -141, -165, -162, 104, 102, 109, 107, 121, 101, -155, 73, -147, 103, 123, -157, 76, -154, -143, 115, 125, 89, -144,
        -45, 137, 140, 148, -52, -53, -55, 143, 145, 137, -56, -54, -52, 138, 135, 148, 141, 139, 143, -53, 153, -53, 148, 147, -53, 143, -60, -56, 137, 148, 140, -51,
        -149, 136, 146, 150, -136, -131, -125, 143, 145, 138, -120, -160, -152, 145, 131, 146, 138, 146, 131, -131, 147, -118, 148, 154, -151, 140, -127, -122, 141, 150, 143, -122,
        -130, 143, 155, 154, -125, -124, -125, 152, 150, 147, -113, -135, -127, 154, 146, 149, 150, 153, 141, -122, 157, -119, 158, 152, -132, 152, -124, -122, 151, 162, 152, -120,
        -87, 130, 136, 135, -93, -87, -90, 131, 132, 132, -85, -88, -90, 142, 129, 135, 135, 138, 128, -93, 133, -89, 136, 135, -89, 137, -89, -91, 133, 134, 134, -89,
        -109, 120, 114, 120, -109, -107, -109, 116, 118, 114, -110, -108, -104, 120, 116, 112, 118, 119, 119, -118, 115, -103, 120, 118, -104, 113, -109, -107, 118, 122, 115, -112,
        -99, 132, 136, 136, -86, -82, -84, 141, 119, 133, -85, -100, -93, 139, 134, 133, 141, 136, 136, -93, 139, -81, 137, 131, -100, 135, -85, -87, 140, 141, 141, -90,
        -74, 139, 139, 131, -67, -70, -65, 141, 138, 140, -71, -70, -58, 138, 135, 129, 136, 127, 138, -71, 134, -65, 137, 128, -76, 140, -75, -73, 138, 138, 128, -72,
        -143, 146, 140, 146, -144, -142, -139, 141, 146, 143, -145, -141, -130, 143, 142, 149, 139, 145, 142, -137, 147, -143, 145, 143, -151, 146, -143, -150, 143, 138, 143, -144,
        -129, 137, 124, 118, -118, -128, -123, 143, 130, 149, -123, -108, -119, 148, 132, 128, 140, 127, 141, -128, 124, -131, 126, 129, -121, 148, -128, -123, 133, 120, 139, -127,
        -112, 115, 120, 124, -109, -93, -102, 122, 122, 118, -102, -116, -116, 124, 119, 122, 120, 124, 114, -101, 120, -91, 120, 123, -116, 119, -102, -100, 118, 118, 123, -97,
        -118, 136, 141, 144, -110, -105, -102, 142, 132, 145, -108, -117, -108, 143, 140, 146, 146, 146, 131, -113, 149, -102, 155, 146, -116, 142, -107, -105, 143, 155, 151, -110,
        -108, 147, 142, 146, -97, -96, -94, 147, 144, 144, -92, -105, -106, 146, 141, 141, 147, 151, 140, -96, 145, -99, 159, 144, -102, 147, -94, -96, 147, 152, 153, -98,
        -111, 122, 121, 123, -109, -103, -106, 128, 127, 121, -104, -127, -114, 130, 119, 118, 123, 127, 123, -107, 125, -102, 124, 134, -115, 121, -112, -105, 125, 131, 127, -108,
        -102, 119, 121, 129, -94, -97, -97, 128, 123, 115, -101, -106, -100, 128, 121, 122, 120, 120, 114, -97, 120, -96, 126, 127, -101, 115, -97, -101, 121, 128, 118, -105,
        -172, 117, 112, 125, -160, -160, -158, 127, 113, 111, -159, -171, -171, 120, 116, 135, 118, 121, 115, -166, 119, -157, 120, 117, -176, 126, -164, -162, 125, 126, 122, -165,
        -119, 106, 105, 109, -95, -102, -91, 106, 106, 105, -91, -110, -121, 108, 102, 109, 112, 116, 101, -110, 112, -95, 108, 113, -111, 101, -100, -107, 103, 117, 110, -98,
        -135, 153, 154, 160, -130, -129, -127, 152, 152, 149, -126, -137, -137, 157, 155, 156, 154, 159, 148, -133, 155, -128, 161, 156, -140, 151, -128, -131, 154, 161, 155, -128,
        -114, 133, 144, 141, -110, -111, -104, 142, 147, 137, -117, -113, -115, 139, 138, 140, 140, 142, 138, -112, 140, -103, 139, 144, -119, 139, -117, -112, 140, 146, 138, -110,
        -116, 125, 138, 147, -106, -106, -113, 133, 126, 126, -104, -115, -116, 123, 119, 128, 132, 135, 125, -115, 138, -100, 134, 136, -110, 129, -114, -109, 127, 139, 130, -110,
        -82, 148, 140, 135, -89, -99, -97, 149, 144, 146, -88, -77, -83, 149, 146, 140, 155, 148, 149, -89, 140, -88, 148, 144, -88, 146, -97, -100, 152, 144, 144, -100,
        -141, 170, 169, 180, -149, -142, -143, 172, 174, 169, -144, -139, -130, 175, 171, 172, 169, 174, 171, -138, 176, -149, 170, 177, -143, 177, -138, -140, 166, 175, 175, -146,
        -96, 85, 96, 93, -89, -87, -87, 93, 95, 90, -89, -89, -93, 99, 89, 99, 96, 99, 93, -86, 95, -91, 91, 96, -94, 84, -91, -90, 89, 100, 97, -92,
        -120, 201, 207, 199, -131, -123, -120, 209, 201, 199, -117, -124, -124, 213, 199, 196, 210, 203, 203, -120, 215, -121, 198, 208, -121, 211, -120, -128, 202, 209, 206, -124,
        -166, 158, 167, 171, -169, -163, -161, 174, 165, 158, -159, -166, -162, 173, 162, 171, 170, 175, 163, -168, 177, -158, 173, 175, -166, 172, -159, -163, 167, 176, 175, -166,
        -126, 156, 162, 163, -136, -132, -118, 162, 159, 158, -128, -122, -131, 155, 154, 159, 155, 162, 156, -128, 161, -124, 163, 157, -128, 156, -133, -126, 153, 166, 162, -132,
        -111, 140, 153, 158, -110, -106, -106, 155, 152, 136, -112, -112, -121, 138, 141, 141, 146, 141, 152, -116, 148, -110, 134, 161, -114, 140, -112, -108, 145, 152, 129, -106,
        -118, 138, 143, 146, -112, -117, -111, 142, 141, 136, -114, -121, -121, 143, 137, 140, 144, 152, 138, -112, 147, -112, 145, 150, -116, 139, -110, -107, 138, 152, 145, -110,
        -136, 130, 133, 137, -130, -123, -130, 137, 134, 135, -126, -132, -138, 129, 125, 139, 133, 142, 130, -128, 139, -130, 136, 139, -137, 133, -127, -138, 136, 140, 133, -129,
        -137, 142, 139, 140, -138, -144, -136, 138, 147, 145, -137, -149, -145, 145, 135, 144, 147, 145, 139, -138, 148, -147, 143, 146, -134, 146, -134, -138, 149, 142, 148, -139,
        -146, 176, 179, 181, -147, -144, -139, 186, 176, 178, -140, -137, -132, 179, 179, 180, 179, 181, 187, -140, 188, -144, 176, 179, -139, 186, -142, -138, 176, 186, 184, -139,
        -167, 166, 179, 177, -159, -157, -153, 182, 178, 164, -150, -169, -164, 178, 172, 173, 174, 180, 172, -162, 180, -151, 172, 176, -164, 171, -157, -151, 169, 184, 169, -150,
        -159, 149, 152, 144, -157, -148, -153, 156, 147, 151, -148, -161, -154, 146, 147, 150, 154, 162, 142, -158, 155, -151, 150, 157, -155, 155, -155, -150, 154, 149, 151, -149,
        -151, 155, 162, 174, -156, -147, -152, 158, 157, 167, -155, -143, -158, 165, 153, 159, 157, 162, 158, -152, 166, -149, 157, 160, -152, 155, -151, -148, 164, 168, 163, -145,
        -110, 136, 152, 151, -103, -110, -111, 155, 133, 134, -105, -109, -105, 142, 151, 155, 144, 133, 150, -109, 150, -107, 113, 146, -101, 153, -104, -110, 127, 153, 156, -101,
        -146, 153, 156, 163, -141, -137, -134, 152, 148, 153, -131, -141, -136, 158, 148, 154, 154, 155, 154, -139, 152, -133, 164, 153, -146, 157, -132, -132, 158, 164, 155, -137,
        -261, 241, 251, 258, -255, -238, -244, 249, 246, 240, -233, -263, -258, 248, 247, 251, 254, 259, 237, -255, 253, -246, 251, 252, -264, 248, -252, -253, 249, 264, 251, -238,
        -266, 269, 274, 285, -265, -267, -270, 281, 270, 270, -259, -279, -268, 278, 271, 271, 276, 285, 264, -267, 284, -266, 282, 275, -268, 275, -269, -266, 272, 285, 274, -260,
        -264, 264, 272, 279, -248, -258, -257, 270, 264, 258, -246, -250, -236, 273, 261, 267, 270, 276, 266, -255, 274, -253, 270, 274, -262, 262, -254, -249, 263, 285, 276, -251,
        -265, 268, 275, 281, -251, -252, -251, 273, 273, 264, -258, -250, -246, 274, 262, 270, 269, 281, 265, -255, 276, -257, 284, 277, -269, 271, -260, -257, 270, 279, 269, -255,
        -256, 272, 277, 283, -240, -247, -247, 279, 280, 271, -248, -251, -218, 274, 271, 277, 279, 276, 268, -247, 282, -248, 281, 275, -244, 275, -252, -249, 272, 282, 277, -249,
        -259, 246, 264, 265, -234, -244, -245, 255, 259, 252, -234, -264, -240, 264, 252, 259, 263, 264, 245, -257, 261, -249, 259, 269, -265, 257, -252, -253, 254, 264, 261, -250,
        -268, 254, 269, 270, -268, -258, -265, 265, 269, 252, -259, -269, -265, 270, 260, 265, 260, 267, 260, -264, 270, -252, 268, 269, -273, 266, -262, -257, 260, 279, 267, -256,
        -140, 156, 154, 150, -145, -148, -146, 161, 165, 161, -153, -140, -141, 162, 155, 161, 159, 158, 164, -142, 151, -141, 155, 157, -140, 160, -151, -147, 161, 153, 153, -148,
        -270, 260, 278, 279, -266, -253, -255, 274, 273, 271, -251, -279, -273, 272, 268, 268, 272, 279, 265, -262, 272, -252, 277, 278, -271, 270, -255, -266, 274, 285, 278, -252,
        -277, 259, 273, 274, -262, -263, -268, 275, 259, 260, -262, -264, -257, 266, 260, 264, 271, 272, 257, -261, 270, -261, 268, 274, -272, 268, -262, -261, 260, 278, 270, -262,
        -266, 259, 277, 285, -259, -255, -263, 274, 268, 270, -255, -258, -256, 274, 264, 273, 275, 278, 267, -259, 274, -257, 277, 280, -262, 267, -258, -258, 276, 284, 276, -261,
        -260, 265, 279, 279, -254, -255, -255, 270, 268, 267, -249, -258, -251, 279, 267, 274, 273, 282, 267, -255, 284, -253, 283, 278, -261, 268, -253, -253, 270, 277, 280, -255,
        -257, 259, 269, 267, -249, -258, -261, 266, 268, 270, -261, -251, -246, 266, 264, 270, 269, 268, 259, -256, 274, -254, 271, 274, -254, 267, -258, -249, 272, 273, 277, -262,
        -276, 257, 263, 265, -264, -263, -263, 266, 259, 262, -252, -280, -278, 264, 258, 259, 262, 264, 258, -267, 265, -258, 275, 265, -277, 260, -262, -256, 259, 269, 259, -267,
        -300, 250, 267, 268, -294, -285, -282, 260, 260, 251, -279, -299, -296, 265, 252, 263, 258, 265, 251, -294, 260, -279, 267, 267, -306, 259, -293, -294, 258, 268, 258, -283,
        -266, 255, 256, 255, -262, -251, -260, 255, 255, 253, -257, -277, -272, 265, 258, 260, 260, 261, 257, -265, 267, -263, 259, 261, -276, 250, -257, -252, 255, 262, 250, -257,
        -274, 265, 280, 282, -272, -266, -269, 278, 270, 263, -265, -277, -274, 279, 258, 270, 268, 275, 265, -269, 276, -268, 277, 286, -279, 271, -269, -263, 273, 291, 275, -272,
        -282, 263, 271, 267, -272, -265, -267, 272, 263, 265, -259, -278, -273, 273, 251, 270, 274, 277, 262, -267, 269, -261, 273, 270, -282, 260, -265, -266, 265, 277, 266, -261,
        -269, 267, 286, 283, -277, -272, -276, 276, 274, 272, -275, -270, -259, 276, 275, 278, 276, 286, 271, -276, 286, -274, 288, 285, -268, 273, -271, -270, 277, 287, 277, -278,
        -280, 263, 271, 282, -268, -261, -266, 273, 267, 267, -261, -277, -274, 278, 264, 276, 273, 279, 260, -273, 280, -261, 278, 281, -283, 274, -268, -261, 275, 280, 280, -267,
        -276, 267, 282, 286, -269, -261, -270, 275, 276, 274, -261, -278, -272, 276, 263, 279, 275, 287, 269, -266, 279, -262, 280, 287, -282, 277, -266, -267, 275, 285, 280, -269,
        -273, 262, 279, 280, -269, -262, -269, 271, 269, 267, -260, -275, -275, 275, 261, 271, 271, 280, 267, -264, 278, -259, 282, 273, -265, 267, -265, -259, 261, 276, 270, -259,
        -282, 263, 273, 278, -269, -266, -267, 270, 269, 253, -262, -277, -283, 274, 255, 261, 258, 270, 257, -271, 272, -264, 274, 269, -273, 262, -272, -273, 265, 270, 268, -268,
        -204, 255, 255, 252, -234, -227, -231, 251, 257, 253, -236, -200, -200, 256, 254, 255, 256, 254, 246, -226, 255, -229, 256, 253, -196, 259, -233, -236, 252, 254, 251, -228,
        -240, 260, 276, 284, -238, -252, -257, 289, 282, 270, -244, -233, -230, 285, 277, 287, 277, 289, 281, -241, 267, -242, 287, 291, -247, 268, -251, -247, 284, 283, 276, -249,
        -278, 246, 264, 271, -265, -271, -265, 269, 257, 259, -267, -272, -271, 269, 256, 259, 263, 264, 257, -270, 263, -264, 269, 274, -278, 258, -270, -271, 260, 266, 264, -264,
        -257, 264, 272, 268, -257, -250, -255, 273, 274, 259, -250, -255, -252, 276, 269, 268, 271, 271, 268, -254, 278, -247, 269, 272, -267, 272, -254, -255, 272, 278, 274, -248,
        -270, 269, 269, 275, -263, -266, -266, 274, 271, 261, -263, -278, -268, 273, 265, 268, 273, 275, 265, -267, 274, -264, 281, 274, -275, 269, -268, -264, 275, 284, 272, -268,
        -275, 262, 273, 281, -278, -266, -265, 267, 272, 271, -263, -287, -278, 270, 265, 270, 274, 282, 261, -268, 281, -270, 273, 273, -283, 269, -268, -263, 271, 281, 277, -271,
        -284, 272, 277, 281, -284, -268, -270, 283, 278, 266, -270, -293, -291, 276, 266, 281, 274, 284, 271, -281, 283, -267, 289, 286, -287, 271, -277, -274, 278, 293, 277, -270,
        -271, 258, 272, 265, -274, -268, -269, 265, 263, 263, -260, -278, -276, 264, 264, 269, 267, 274, 261, -264, 270, -259, 267, 269, -272, 261, -264, -268, 264, 279, 268, -266,
        -255, 252, 264, 265, -256, -248, -252, 254, 255, 246, -250, -268, -267, 254, 253, 260, 256, 267, 254, -255, 260, -246, 263, 260, -260, 255, -259, -251, 252, 263, 259, -256,
        -242, 280, 287, 287, -250, -244, -247, 285, 281, 275, -240, -228, -227, 286, 279, 282, 284, 287, 282, -244, 286, -244, 289, 283, -241, 282, -252, -248, 286, 284, 287, -244,
        -262, 266, 273, 273, -257, -248, -249, 277, 269, 270, -244, -271, -263, 264, 263, 270, 270, 278, 261, -257, 277, -248, 275, 271, -256, 270, -251, -250, 272, 276, 269, -251,
        -269, 268, 279, 282, -266, -262, -268, 277, 276, 270, -260, -275, -272, 284, 271, 276, 279, 280, 273, -270, 285, -266, 285, 284, -276, 271, -260, -269, 271, 282, 278, -265,
        -279, 273, 281, 284, -274, -273, -265, 280, 276, 275, -263, -280, -273, 284, 267, 280, 282, 287, 264, -278, 278, -265, 285, 280, -281, 271, -276, -269, 273, 287, 278, -271,
        -279, 279, 288, 298, -270, -266, -266, 290, 281, 276, -261, -283, -278, 286, 272, 284, 288, 292, 274, -267, 288, -262, 289, 289, -279, 285, -267, -272, 282, 291, 290, -265,
        -269, 269, 275, 280, -265, -260, -261, 280, 276, 271, -262, -277, -268, 276, 272, 275, 280, 280, 272, -265, 280, -255, 260, 277, -271, 270, -257, -262, 275, 270, 276, -255,
        -281, 263, 275, 280, -275, -269, -269, 273, 275, 262, -268, -289, -277, 277, 271, 276, 270, 285, 271, -273, 277, -269, 284, 276, -283, 272, -274, -272, 272, 285, 275, -267,
        -264, 259, 276, 276, -264, -259, -260, 262, 262, 263, -258, -272, -268, 271, 262, 262, 265, 273, 262, -265, 275, -263, 274, 273, -281, 263, -266, -259, 273, 275, 275, -264,
        -260, 252, 262, 267, -253, -248, -255, 263, 259, 259, -253, -255, -245, 264, 262, 256, 258, 267, 258, -251, 262, -249, 268, 266, -259, 261, -257, -252, 258, 266, 259, -255,
        -277, 275, 282, 289, -269, -262, -261, 282, 280, 274, -268, -276, -278, 284, 266, 282, 277, 286, 269, -270, 280, -262, 282, 282, -281, 271, -272, -264, 272, 294, 281, -269,
        -274, 262, 270, 277, -261, -257, -258, 272, 277, 271, -256, -269, -267, 273, 270, 275, 279, 277, 266, -263, 278, -259, 275, 273, -276, 274, -257, -258, 269, 280, 275, -259,
        -282, 272, 284, 291, -281, -274, -278, 289, 280, 280, -278, -284, -283, 280, 269, 278, 275, 282, 267, -277, 290, -273, 283, 282, -282, 272, -274, -275, 278, 295, 278, -272,
        -285, 264, 285, 282, -277, -275, -281, 277, 277, 269, -274, -288, -285, 276, 271, 274, 280, 286, 275, -278, 289, -277, 288, 292, -286, 276, -281, -277, 276, 286, 286, -274,
        -279, 264, 274, 278, -281, -270, -272, 279, 275, 263, -272, -288, -283, 271, 269, 276, 276, 274, 270, -273, 275, -261, 285, 277, -281, 273, -274, -279, 273, 285, 278, -271,
        -291, 262, 275, 281, -282, -271, -269, 273, 274, 265, -269, -290, -282, 280, 272, 270, 278, 279, 267, -282, 278, -271, 267, 285, -284, 271, -280, -274, 274, 277, 274, -279,
        -268, 274, 280, 285, -261, -261, -257, 279, 280, 267, -252, -266, -265, 278, 271, 277, 281, 281, 270, -266, 282, -258, 287, 283, -264, 269, -260, -258, 279, 292, 277, -262,
        -229, 266, 270, 272, -231, -217, -218, 273, 264, 265, -218, -225, -231, 265, 271, 267, 269, 278, 264, -225, 272, -218, 269, 272, -229, 272, -221, -220, 264, 272, 267, -221,
        -284, 275, 286, 285, -280, -279, -275, 285, 283, 272, -271, -291, -284, 282, 267, 280, 278, 289, 269, -278, 284, -268, 292, 285, -286, 277, -279, -274, 273, 287, 277, -278,
        -258, 270, 277, 284, -254, -256, -252, 282, 280, 273, -257, -258, -258, 285, 276, 277, 277, 288, 273, -254, 280, -252, 281, 282, -257, 277, -252, -250, 275, 288, 279, -251,
        -266, 280, 291, 294, -260, -262, -260, 282, 281, 284, -256, -267, -271, 290, 275, 290, 289, 290, 278, -265, 285, -256, 294, 290, -270, 288, -261, -262, 283, 292, 290, -263,
        -277, 295, 305, 308, -273, -270, -279, 306, 302, 296, -265, -289, -286, 301, 291, 301, 300, 313, 293, -272, 308, -273, 306, 309, -287, 298, -278, -272, 297, 313, 308, -273,
        -258, 257, 266, 261, -247, -237, -235, 261, 257, 255, -240, -267, -256, 259, 249, 257, 263, 260, 258, -235, 264, -237, 263, 267, -263, 253, -230, -235, 260, 267, 269, -234,
        -274, 272, 283, 288, -265, -260, -264, 287, 281, 281, -260, -275, -273, 279, 275, 281, 283, 286, 274, -269, 286, -262, 288, 287, -280, 274, -270, -271, 277, 283, 286, -264,
        -279, 271, 283, 285, -272, -269, -267, 279, 273, 270, -258, -285, -285, 277, 273, 283, 276, 282, 272, -274, 280, -259, 281, 284, -285, 277, -265, -263, 275, 282, 279, -266,
        -291, 276, 283, 282, -288, -284, -283, 276, 277, 276, -274, -290, -284, 283, 274, 280, 284, 286, 268, -286, 281, -283, 279, 286, -291, 275, -282, -281, 280, 285, 282, -279,
        -270, 268, 283, 282, -268, -259, -260, 282, 277, 271, -253, -278, -271, 280, 262, 278, 269, 279, 269, -259, 279, -258, 284, 284, -272, 272, -260, -262, 273, 287, 273, -258,
        -292, 281, 287, 288, -282, -281, -277, 289, 284, 278, -280, -292, -293, 290, 282, 283, 282, 288, 280, -288, 295, -277, 290, 288, -294, 281, -284, -279, 282, 298, 287, -280,
        -126, 170, 165, 159, -128, -132, -137, 162, 164, 174, -157, -130, -130, 175, 170, 170, 166, 163, 171, -133, 167, -150, 172, 165, -125, 174, -127, -142, 170, 167, 169, -144,
        -241, 286, 288, 292, -242, -237, -240, 284, 284, 285, -240, -251, -246, 284, 278, 282, 286, 289, 284, -241, 291, -236, 295, 283, -248, 285, -236, -233, 285, 289, 286, -236,
        -240, 252, 252, 253, -238, -242, -239, 253, 250, 253, -238, -246, -227, 253, 246, 254, 252, 255, 244, -240, 254, -233, 253, 255, -237, 254, -234, -236, 248, 262, 260, -238,
        -275, 269, 281, 279, -273, -265, -268, 275, 274, 275, -268, -281, -280, 276, 272, 274, 278, 274, 273, -274, 280, -260, 277, 276, -273, 275, -262, -270, 274, 279, 276, -263,
        -282, 284, 279, 282, -279, -276, -276, 280, 279, 285, -273, -285, -282, 280, 270, 280, 281, 279, 281, -286, 290, -269, 288, 284, -287, 277, -274, -274, 284, 282, 285, -273,
        -165, 87, 102, 100, -160, -156, -161, 98, 95, 94, -153, -199, -201, 99, 85, 90, 102, 104, 84, -170, 99, -160, 106, 98, -192, 98, -162, -156, 89, 109, 102, -158,
        -1, 56, 62, 54, -6, -17, -5, 55, 59, 61, -12, -5, -7, 51, 62, 53, 53, 57, 56, -10, 55, -13, 49, 54, -1, 52, -6, -7, 58, 57, 58, -9,
        -3, 33, 27, 25, 19, -3, 0, 23, 29, 26, 5, -4, 6, 26, 31, 31, 24, 28, 30, -6, 26, -4, 31, 29, 21, 25, 0, 11, 31, 23, 25, 2,
        3, 12, 11, 12, 9, 17, 21, 12, 18, 13, 19, -2, -1, 15, 11, 12, 16, 13, 16, 13, 14, 20, 14, 16, 6, 9, 9, 12, 6, 11, 8, 15,
        18, 15, 20, 20, 9, 16, 21, 26, 20, 14, 18, 17, 9, 17, 23, 25, 23, 20, 21, 18, 22, 18, 18, 26, 17, 18, 13, 20, 20, 27, 18, 20,
        20, 30, 27, 27, 19, 29, 36, 32, 32, 31, 26, 24, 6, 29, 29, 30, 32, 26, 32, 28, 27, 30, 30, 25, 21, 28, 27, 26, 33, 31, 26, 28,
        30, 43, 48, 41, 30, 34, 24, 48, 46, 46, 13, 28, 23, 48, 48, 48, 46, 49, 46, 35, 48, 27, 46, 47, 27, 48, 32, 32, 46, 50, 49, 22,
        -6, 28, 28, 29, -15, -9, -15, 21, 29, 29, -9, -6, -13, 29, 37, 19, 32, 29, 25, -13, 25, -3, 20, 25, -7, 24, -8, -11, 30, 25, 19, -10,
        -13, 10, 15, 7, -9, -2, -3, 4, 10, 1, -4, -9, -10, 14, 1, 13, 11, 7, 1, -3, 7, -4, 14, 7, -9, 1, -2, -9, 9, 15, 3, -2,
        15, 20, 31, 27, 22, 20, 13, 29, 24, 30, 23, 15, 13, 23, 24, 30, 23, 27, 22, 13, 30, 22, 31, 24, 13, 28, 15, 18, 28, 31, 33, 18,
        51, 19, 15, 14, 20, 2, -1, 15, 17, 16, 2, 39, 59, 12, 15, 13, 15, 11, 16, 4, 16, 7, 12, 15, 30, 19, 3, 5, 19, 13, 20, 9,
        23, 21, 19, 14, 25, 28, 24, 21, 24, 25, 23, 38, 35, 17, 22, 19, 20, 20, 23, 25, 16, 22, 13, 16, 23, 21, 22, 22, 22, 17, 17, 23,
        31, 32, 26, 26, 21, 31, 36, 24, 31, 33, 31, 20, 16, 30, 26, 30, 30, 28, 31, 32, 28, 33, 32, 23, 35, 24, 26, 28, 29, 23, 28, 33,
        37, 27, 29, 29, 34, 34, 38, 32, 33, 29, 36, 42, 48, 31, 29, 29, 34, 31, 33, 37, 30, 35, 31, 32, 38, 34, 30, 30, 31, 33, 30, 38,
        19, 34, 34, 28, 21, 28, 26, 40, 34, 34, 17, 11, 13, 36, 32, 37, 38, 36, 35, 18, 37, 18, 35, 39, 20, 39, 24, 22, 36, 38, 37, 19,
        18, 13, 15, 12, 4, 0, -1, 9, 21, 11, 3, 27, 24, 10, 17, 14, 11, 3, 16, 14, 14, -5, 5, 15, 16, 11, 8, 3, 10, 7, 7, 7,
        -22, 17, 28, 23, -19, -15, -21, 25, 26, 26, -24, -30, -29, 28, 25, 19, 26, 26, 20, -24, 26, -24, 27, 20, -30, 19, -25, -20, 25, 29, 19, -18,
        31, 25, 20, 15, 26, 22, 27, 19, 24, 21, 16, 18, 16, 20, 20, 22, 16, 22, 17, 25, 24, 23, 23, 21, 21, 27, 27, 28, 20, 21, 22, 23,
        7, -7, -4, 3, 16, 19, 18, 1, 0, -3, 19, 12, 8, -2, -7, -2, -2, -1, -4, 18, -1, 18, 1, -2, 12, -6, 16, 15, -1, 2, -3, 17,
        32, 19, 15, 11, 30, 24, 25, 17, 15, 29, 18, 36, 25, 24, 25, 20, 25, 20, 21, 25, 21, 16, 13, 16, 32, 18, 25, 17, 20, 14, 19, 24,
        34, 12, 11, 2, 21, 29, 23, 5, 8, 15, 27, 33, 35, 4, 14, 10, 7, 2, 11, 29, 9, 21, 6, 3, 38, 10, 27, 31, 8, -7, 14, 24,
        23, 8, 11, 11, 22, 36, 31, 6, 9, 11, 36, 12, 1, 9, 10, 12, 11, 10, 7, 37, 13, 32, 11, 12, 35, 11, 41, 37, 11, 7, 12, 39,
        21, -1, -4, 0, 20, 24, 30, -1, 1, 1, 24, 14, 7, -1, -1, 3, 2, -2, 4, 26, -4, 19, 1, -5, 21, 7, 27, 27, 2, 3, 2, 31,
        -2, -3, 4, 8, 7, 3, 5, -5, 0, -5, 4, 4, 0, 5, -6, -2, -3, -1, -5, 2, 2, 3, -4, 0, 1, -3, 6, 7, -3, 3, 5, 12,
        -5, 29, 27, 33, -9, -1, -5, 30, 32, 29, -6, -8, -7, 25, 21, 29, 24, 24, 21, -11, 28, -5, 25, 33, -9, 31, -4, -7, 22, 23, 25, -5,
        58, -34, -42, -41, 49, 53, 55, -38, -36, -37, 62, 57, 52, -38, -46, -38, -42, -44, -38, 51, -40, 48, -44, -46, 57, -35, 60, 63, -34, -44, -44, 55,
        35, -9, -9, -4, 29, 34, 36, -5, -7, -9, 43, 36, 36, 0, -5, -11, -6, 0, -13, 35, -5, 35, -8, -4, 31, -8, 36, 37, -12, -2, -9, 38,
        21, -14, -20, -12, 17, 12, 7, -19, -14, -22, 12, 19, 14, -20, -12, -17, -15, -19, -12, 19, -10, 13, -20, -24, 39, -14, 11, 12, -18, -20, -16, 17,
        43, -25, -36, -32, 27, 45, 45, -28, -31, -38, 40, 43, 38, -27, -28, -29, -22, -28, -27, 41, -28, 36, -28, -31, 33, -24, 38, 38, -31, -27, -27, 46,
        47, 30, 31, 27, 160, 39, 42, 29, 29, 26, 92, 41, 182, 21, 26, 28, 24, 27, 24, 42, 28, 49, 26, 26, 46, 26, 65, 63, 22, 28, 24, 40,
        21, 11, 9, 13, 19, 13, 16, 10, 12, 8, 17, 15, 21, 4, 9, 9, 3, 6, 9, 16, 11, 23, 8, 12, 15, 6, 26, 15, 9, 11, 5, 15,
        -40, 32, 33, 42, -35, -37, -30, 38, 43, 41, -29, -41, -33, 36, 32, 39, 43, 34, 34, -30, 44, -36, 39, 35, -34, 36, -27, -30, 31, 42, 43, -32,
        43, -50, -40, -44, 44, 45, 51, -41, -48, -44, 52, 50, 45, -43, -44, -43, -42, -46, -48, 50, -49, 52, -47, -42, 44, -49, 50, 49, -46, -42, -47, 48,
        21, -24, -22, -23, 20, 26, 22, -27, -23, -21, 21, 25, 26, -26, -19, -19, -16, -25, -20, 21, -16, 26, -18, -16, 21, -26, 19, 26, -25, -24, -25, 18,
        48, -14, -10, -16, 38, 43, 37, -14, -12, -11, 36, 53, 53, -14, -11, -14, -11, -13, -4, 47, -13, 38, -14, -16, 42, -10, 39, 41, -17, -14, -9, 39,
        -66, 66, 72, 79, -68, -58, -65, 70, 67, 60, -66, -76, -66, 66, 67, 70, 66, 74, 57, -63, 68, -65, 74, 66, -74, 68, -59, -61, 66, 76, 70, -66,
        68, -15, -19, -35, 61, 61, 73, -23, -12, -18, 58, 66, 71, -22, -20, -16, -33, -16, -26, 66, -30, 59, -29, -19, 70, -25, 69, 62, -9, -31, -17, 71,
        -23, 24, 25, 27, -26, -33, -26, 25, 23, 22, -25, -25, -29, 26, 22, 28, 23, 28, 25, -24, 26, -27, 29, 30, -26, 21, -30, -22, 30, 24, 33, -26,
        7, -6, -5, -12, 10, 5, 5, -5, -9, -8, 4, 11, 11, -4, -10, -4, -10, -9, -5, 6, -5, 8, -14, -12, 7, -8, 5, 10, -4, -14, -9, 9,
        55, -50, -48, -55, 47, 49, 52, -53, -50, -50, 44, 48, 48, -47, -47, -52, -53, -53, -52, 58, -57, 54, -47, -58, 54, -49, 53, 49, -50, -56, -54, 53,
        32, -42, -30, -36, 39, 34, 35, -34, -42, -36, 36, 33, 32, -37, -34, -34, -39, -37, -36, 32, -35, 42, -34, -33, 33, -40, 36, 33, -40, -38, -40, 37,
        -1, 1, -1, 3, 4, 2, -3, -4, 3, -3, 1, -2, -5, 5, -2, 3, -1, 0, 0, -4, -4, 3, 1, -2, 2, 5, -4, -2, -2, -1, 1, 1,
        1, -3, 1, -5, 0, -5, -5, 1, -1, -2, 4, 3, 4, -4, 0, -3, 5, -4, 2, 2, 1, 5, 5, -5, 1, -1, 4, -4, -3, -2, -4, 3,
        -26, -11, 10, 16, -15, -10, -14, 11, 2, -11, -15, -35, -27, 12, 0, -4, 1, 4, -5, -19, 13, -5, 15, 9, -28, -6, -14, -18, -4, 16, 11, -13,
        31, -25, -26, -25, 19, 23, 26, -22, -21, -16, 25, 28, 28, -30, -23, -19, -26, -28, -15, 26, -27, 21, -22, -23, 19, -20, 26, 21, -25, -29, -25, 26,
        -17, 15, 11, 8, -14, -17, -17, 11, 12, 22, -18, -9, -16, 17, 21, 14, 15, 10, 12, -11, 18, -22, 13, 13, -17, 18, -15, -18, 11, 7, 14, -14,
        5, -2, 3, -1, 2, 2, -2, -5, -2, -2, -4, 6, -5, 3, -2, 0, -4, -4, -4, 1, -4, 3, -3, 4, 1, -5, -3, 5, 0, 0, 1, 0,
        34, -41, -36, -33, 36, 39, 36, -39, -40, -39, 35, 40, 36, -32, -43, -38, -44, -43, -43, 38, -36, 36, -39, -35, 34, -40, 38, 41, -42, -42, -37, 34,
        1, -1, 4, 4, 3, 1, 5, -4, -1, 5, -5, 3, 3, -3, -3, -2, 3, -4, -4, 4, -5, -1, -3, -4, 4, 5, 4, -3, -2, -1, 3, -3,
        -1, -4, 1, 3, 0, -3, 1, -2, -2, -5, -3, 1, -2, -4, -5, -2, -2, -4, 5, 1, -4, 3, 2, -5, 0, 5, 0, -2, -5, 0, 5, 1,
        0, 5, -4, 5, -2, 4, -3, 1, 0, 3, -2, 4, -1, 0, 1, -2, -5, 5, -2, -5, -2, 1, 1, -5, -1, -2, 2, -5, 4, 5, 2, 3,
        3, 0, -3, 1, -5, 5, -1, -5, 4, 3, -3, 2, -4, -1, -4, -4, 1, -5, -2, 3, -2, 1, 3, -5, -2, -3, 2, 1, 2, -5, 3, -3,
        -3, 1, -4, -1, 1, 5, 4, -3, 4, 3, -1, 4, 4, 4, 6, 5, -3, -2, 5, 0, 2, -2, 1, 2, 1, 3, 3, 0, 1, -2, -2, 5,
        -3, -3, 4, 2, 4, -1, 1, 5, 0, 1, -2, 2, 2, -2, 2, 3, -5, 2, 1, -5, -4, 2, 3, -2, -2, -5, 4, 4, 2, -1, -2, 1,
        2, 5, 5, 3, 3, -2, -2, 1, -2, 0, -4, -3, -1, 0, 2, 2, -3, 1, -4, 3, -1, -2, -3, 0, -5, 0, 4, 5, 5, 0, 0, 4,
        2, 4, 0, 1, -5, -3, 3, 1, -5, -6, -1, 1, 1, -4, 0, 1, 0, -2, -4, -3, -4, -5, 2, -4, -5, 2, 2, -2, -5, -1, 2, 0,
        3, 0, 5, 1, 4, 2, 0, -3, 4, -5, -2, 0, 1, -2, -5, -2, -5, 0, -5, 3, 1, 0, 0, 0, 4, 0, 1, 3, 2, 1, -1, -3,
        -1, -1, 3, -4, 5, -2, -2, 4, 5, -3, -4, 0, -3, -2, 1, 1, 4, 4, 0, 0, -4, 0, 2, -5, 4, 5, -5, 5, -3, -2, -2, -2,
        1, 4, -1, 0, -4, 1, 0, -1, 3, -1, -3, 4, -2, -2, -2, 5, -4, -1, 4, 0, -3, 6, 5, -5, 4, -2, 1, 0, 4, -1, 5, -2,
        0, -5, 4, 1, 4, -4, -5, -4, 4, 1, -5, 4, 5, 1, -1, -2, -2, -2, -2, 0, 1, -5, -3, 3, 4, -3, 1, 5, 2, 0, 1, 0,
        1, -3, -1, -5, 5, 4, 1, -2, -2, 3, 1, -3, -4, 3, 5, -4, 2, 5, -5, -2, 5, -2, -2, -5, 4, 3, 0, 5, 1, 2, 1, 0,
        2, 2, -2, -1, 3, 2, 1, -5, 1, 5, -4, -1, 1, -1, -4, 3, 0, 1, 0, 5, -4, 3, -1, -1, -5, 1, -5, -1, -5, 4, -4, -5,
        2, -1, -2, -3, -4, -5, 4, -2, 4, 5, 2, -5, 2, 4, -5, -2, 2, -1, -3, -5, -1, -5, -2, -2, -3, -2, 3, 0, 4, 1, 1, -4,
        -2, 1, 4, 0, 0, 5, -3, 3, -2, -4, 3, 0, 5, 1, -5, -2, 3, 3, 2, -3, 0, 4, 4, 5, -3, 4, 4, -4, -2, -1, 3, 3
}

NNUEModel.BuildAccumulator = function(s)
    local acc={}
    for h=1,NNUEModel.HiddenSize do acc[h]=NNUEModel.HiddenBias[h] end
    local pieceMap=NNUEModel.PieceFeature
    local weights=NNUEModel.InputWeights
    for square=0,127 do
        if on(square) then
            local piece=s.b[square]
            local pieceIndex=pieceMap[piece]
            if pieceIndex~=nil then
                local square64=math.floor(square/16)*8+(square%16)
                local feature=pieceIndex*64+square64
                local base=feature*NNUEModel.HiddenSize
                for h=1,NNUEModel.HiddenSize do acc[h]=acc[h]+weights[base+h] end
            end
        end
    end
    return acc
end

NNUEModel.UpdateAccumulator = function(parent,child,move)
    local source=parent.nnueAcc or NNUEModel.BuildAccumulator(parent)
    local acc={}
    for h=1,NNUEModel.HiddenSize do acc[h]=source[h] end
    local changed={[move.from]=true,[move.to]=true}
    if move.ep then changed[move.to+16*parent.side]=true end
    if move.castle then
        local rookFrom=move.to>move.from and (move.from+3) or (move.from-4)
        local rookTo=move.to>move.from and (move.from+1) or (move.from-1)
        changed[rookFrom]=true
        changed[rookTo]=true
    end
    local pieceMap=NNUEModel.PieceFeature
    local weights=NNUEModel.InputWeights
    local function adjust(piece,square,sign)
        local pieceIndex=pieceMap[piece]
        if pieceIndex==nil then return end
        local square64=math.floor(square/16)*8+(square%16)
        local feature=pieceIndex*64+square64
        local base=feature*NNUEModel.HiddenSize
        for h=1,NNUEModel.HiddenSize do acc[h]=acc[h]+sign*weights[base+h] end
    end
    for square in pairs(changed) do
        adjust(parent.b[square],square,-1)
        adjust(child.b[square],square,1)
    end
    return acc
end

NNUEModel.Evaluate = function(s)
    local acc=s.nnueAcc or NNUEModel.BuildAccumulator(s)
    local score=NNUEModel.OutputBias
    for h=1,NNUEModel.HiddenSize do
        local activation=math.clamp(acc[h]/NNUEModel.Scale,0,16)
        score=score+activation*(NNUEModel.OutputWeights[h]/NNUEModel.Scale)
    end
    return score
end

local function isFiniteNNUEValue(value)
    return type(value)=="number" and value==value
        and value~=math.huge and value~=-math.huge
end

NNUEModel.Validate = function()
    local featureCount=tonumber(NNUEModel.FeatureCount)
    local hiddenSize=tonumber(NNUEModel.HiddenSize)
    local scale=tonumber(NNUEModel.Scale)
    if not featureCount or not hiddenSize or featureCount<1 or hiddenSize<1
        or featureCount%1~=0 or hiddenSize%1~=0 then
        return false,"invalid feature or hidden-unit dimensions"
    end
    if not isFiniteNNUEValue(scale) or scale<=0 then
        return false,"invalid NNUE quantization scale"
    end
    if not isFiniteNNUEValue(NNUEModel.OutputBias) then
        return false,"invalid NNUE output bias"
    end
    local expected=featureCount*hiddenSize
    if type(NNUEModel.InputWeights)~="table" or #NNUEModel.InputWeights~=expected then
        return false,"input-weight count mismatch"
    end
    if type(NNUEModel.HiddenBias)~="table" or #NNUEModel.HiddenBias~=hiddenSize then
        return false,"hidden-bias count mismatch"
    end
    if type(NNUEModel.OutputWeights)~="table" or #NNUEModel.OutputWeights~=hiddenSize then
        return false,"output-weight count mismatch"
    end
    for index=1,expected do
        if not isFiniteNNUEValue(NNUEModel.InputWeights[index]) then
            return false,"non-finite input weight at index "..tostring(index)
        end
    end
    for index=1,hiddenSize do
        if not isFiniteNNUEValue(NNUEModel.HiddenBias[index]) then
            return false,"non-finite hidden bias at index "..tostring(index)
        end
        if not isFiniteNNUEValue(NNUEModel.OutputWeights[index]) then
            return false,"non-finite output weight at index "..tostring(index)
        end
    end
    if type(NNUEModel.PieceFeature)~="table" then
        return false,"piece-feature map is missing"
    end
    local seen={}
    for _,piece in ipairs({"P","N","B","R","Q","K","p","n","b","r","q","k"}) do
        local feature=NNUEModel.PieceFeature[piece]
        if type(feature)~="number" or feature%1~=0 or feature<0 or feature>11 or seen[feature] then
            return false,"piece-feature map is invalid at "..piece
        end
        seen[feature]=true
    end
    return true
end

NNUEModel.GetInfo = function()
    local weightsValid,validationError=NNUEModel.Validate()
    return {Version=NNUEModel.Version,Architecture="768x32 clipped-ReLU sparse NNUE prototype",
        Features=NNUEModel.FeatureCount,HiddenUnits=NNUEModel.HiddenSize,QuantizationScale=NNUEModel.Scale,
        TrainingSamples=NNUEModel.TrainingSamples,ValidationMAE=NNUEModel.ValidationMAE,
        ValidationRMSE=NNUEModel.ValidationRMSE,TrainingTarget=NNUEModel.TrainingTarget,
        WeightsValid=weightsValid==true,ValidationError=validationError,
        IncrementalAccumulator=true,StockfishCompatible=false,
        TrainingIndependentlyValidated=false}
end

-- External provider injection can override the bundled prototype. External providers
-- receive a snapshot and are cached by the dual-word position hash.
local NNUEBridge = {
    Provider = nil,
    BundledEnabled = true,
    Version = NNUEModel.Version,
    Blend = 0.10,
    Evaluations = 0,
    Failures = 0,
    LastError = nil,
    Cache = {},
    CacheOrder = {},
    CacheLimit = 2048,
}

local function nnueSnapshot(s)
    local pieces = {}
    for square=0,127 do
        if on(square) then
            local piece = s.b[square]
            if piece and piece ~= "." then
                pieces[#pieces+1] = {Square=sqName(square), Piece=piece}
            end
        end
    end
    return {
        Pieces=pieces,
        SideToMove=s.side == 1 and "white" or "black",
        CastlingRights=s.castle,
        EnPassant=s.ep >= 0 and sqName(s.ep) or nil,
        HalfmoveClock=s.half,
        FullmoveNumber=s.full,
        Hash=string.format("%08x:%08x", s.hash1 or 0, s.hash2 or 0),
        ScorePerspective="white",
    }
end

NNUEModel.SafeEvaluate = function(s)
    if not NNUEBridge.BundledEnabled then return nil end
    local ok,value=pcall(NNUEModel.Evaluate,s)
    NNUEBridge.Evaluations=NNUEBridge.Evaluations+1
    if not ok or type(value)~="number" or value~=value
        or value==math.huge or value==-math.huge or math.abs(value)>100000 then
        NNUEBridge.Failures=NNUEBridge.Failures+1
        NNUEBridge.LastError=string.sub(tostring(value),1,96)
        return nil
    end
    return value
end

local function getNNUEWhiteScore(s)
    local provider = NNUEBridge.Provider
    if not provider then return NNUEModel.SafeEvaluate(s) end
    local key = string.format("%08x:%08x", s.hash1 or 0, s.hash2 or 0)
    local cached = NNUEBridge.Cache[key]
    if cached ~= nil then return cached end
    local evaluator = type(provider) == "function" and provider
        or (type(provider) == "table" and provider.Evaluate)
    if type(evaluator) ~= "function" then return NNUEModel.SafeEvaluate(s) end
    local ok, value = pcall(evaluator, nnueSnapshot(s))
    NNUEBridge.Evaluations = NNUEBridge.Evaluations + 1
    if not ok or type(value) ~= "number" or value ~= value
        or value == math.huge or value == -math.huge or math.abs(value) > 100000 then
        NNUEBridge.Failures = NNUEBridge.Failures + 1
        NNUEBridge.LastError = string.sub(tostring(value), 1, 96)
        return NNUEModel.SafeEvaluate(s)
    end
    NNUEBridge.Cache[key] = value
    NNUEBridge.CacheOrder[#NNUEBridge.CacheOrder+1] = key
    while #NNUEBridge.CacheOrder > NNUEBridge.CacheLimit do
        local old = table.remove(NNUEBridge.CacheOrder, 1)
        NNUEBridge.Cache[old] = nil
    end
    return value
end

local function evaluate(s)
    local score=0
    local nonKingMaterial=0
    local pawnFiles={[1]={},[-1]={}}
    local pawns={[1]={},[-1]={}}
    local bishops={[1]=0,[-1]=0}
    local rooks={[1]={},[-1]={}}
    local knights={[1]={},[-1]={}}
    local whiteKing,blackKing=nil,nil

    for i=0,127 do
        if on(i) then
            local p=s.b[i]
            if p~="." then
                local side=color(p)
                local kind=lower(p)
                local file=i%16
                local row=math.floor(i/16)
                local pstRow=side==1 and row or (7-row)
                local pstIndex=pstRow*8+file+1
                local positional=(PST[kind] and PST[kind][pstIndex]) or 0
                score=score+side*((VALUE[kind] or 0)+positional)

                if kind~="k" and kind~="p" then
                    nonKingMaterial=nonKingMaterial+(VALUE[kind] or 0)
                end
                if kind=="p" then
                    pawnFiles[side][file]=(pawnFiles[side][file] or 0)+1
                    table.insert(pawns[side],i)
                elseif kind=="b" then
                    bishops[side]=bishops[side]+1
                elseif kind=="n" then
                    table.insert(knights[side],i)
                elseif kind=="r" then
                    table.insert(rooks[side],i)
                elseif kind=="k" then
                    if side==1 then whiteKing=i else blackKing=i end
                end
            end
        end
    end

    -- Pawn structure: doubled and isolated pawns are small long-term liabilities;
    -- passed pawns gain value as they approach promotion.
    for _,side in ipairs({1,-1}) do
        for file,count in pairs(pawnFiles[side]) do
            if count>1 then score=score-side*(count-1)*14 end
            if (pawnFiles[side][file-1] or 0)==0
            and (pawnFiles[side][file+1] or 0)==0 then
                score=score-side*11*count
            end
        end
        for _,sq in ipairs(pawns[side]) do
            local file=sq%16
            local row=math.floor(sq/16)
            local passed=true
            for _,enemySq in ipairs(pawns[-side]) do
                local enemyFile=enemySq%16
                local enemyRow=math.floor(enemySq/16)
                local enemyAhead=(side==1 and enemyRow<row) or (side==-1 and enemyRow>row)
                if math.abs(enemyFile-file)<=1 and enemyAhead then
                    passed=false
                    break
                end
            end
            if passed then
                local advance=side==1 and (6-row) or (row-1)
                score=score+side*(18+math.max(0,advance)*8+math.max(0,advance-3)*5)
            end
        end
    end

    -- Stable knight outposts: reward an advanced square supported by a pawn
    -- when opposing pawns cannot chase the knight away.
    local function pawnProtects(square, side)
        local sourceRank=square+16*side
        local pawn=side==1 and "P" or "p"
        return (on(sourceRank-1) and s.b[sourceRank-1]==pawn)
            or (on(sourceRank+1) and s.b[sourceRank+1]==pawn)
    end
    for _,side in ipairs({1,-1}) do
        for _,square in ipairs(knights[side]) do
            local row=math.floor(square/16)
            local file=square%16
            local advanced=(side==1 and row<=3) or (side==-1 and row>=4)
            if advanced and pawnProtects(square,side) then
                local challengeable=false
                for _,enemyPawn in ipairs(pawns[-side]) do
                    local enemyRow=math.floor(enemyPawn/16)
                    local enemyFile=enemyPawn%16
                    local enemyCanAdvance=(side==1 and enemyRow<row) or (side==-1 and enemyRow>row)
                    if enemyCanAdvance and math.abs(enemyFile-file)<=1 then
                        challengeable=true
                        break
                    end
                end
                if not challengeable then score=score+side*22 end
            end
        end
    end

    -- A bishop pair is a useful asset in open positions.
    if bishops[1]>=2 then score=score+28 end
    if bishops[-1]>=2 then score=score-28 end

    -- Rooks become more active on files without friendly pawns, especially
    -- fully open files. This is intentionally modest to avoid overvaluing them.
    for _,side in ipairs({1,-1}) do
        for _,sq in ipairs(rooks[side]) do
            local file=sq%16
            local friendlyPawns=pawnFiles[side][file] or 0
            local enemyPawns=pawnFiles[-side][file] or 0
            if friendlyPawns==0 then
                score=score+side*(enemyPawns==0 and 18 or 9)
            end
        end
    end

    -- In endings the king becomes active; during middlegames, reward its pawn
    -- shield and penalize a king ring that is under sustained attack.
    if nonKingMaterial<2600 then
        local function kingCenterBonus(square)
            if not square then return 0 end
            local f=square%16
            local r=math.floor(square/16)
            return (7-(math.abs(f-3.5)+math.abs(r-3.5)))*9
        end
        score=score+kingCenterBonus(whiteKing)-kingCenterBonus(blackKing)
    end
    local function kingSafety(side,king)
        if not king then return 0 end
        local safety=0
        if inCheck(s,side) then safety=safety-34 end
        local pressure=0
        for _,d in ipairs(KING) do
            local target=king+d
            if on(target) and attacked(s,target,-side) then pressure=pressure+1 end
        end
        safety=safety-pressure*8
        local shieldRank=king+(side==1 and -16 or 16)
        local pawn=side==1 and "P" or "p"
        for offset=-1,1 do
            local shieldSquare=shieldRank+offset
            if on(shieldSquare) and s.b[shieldSquare]==pawn then safety=safety+9 end
        end
        return safety
    end
    score=score+kingSafety(1,whiteKing)-kingSafety(-1,blackKing)

    -- Blend an optional trained network with the transparent classical score.
    -- Both scores are WHITE-centric centipawns; the provider is isolated so a
    -- corrupt/missing model can never disable the baseline evaluator.
    local blend = math.clamp(tonumber(NNUEBridge.Blend) or 0.22, 0, 1)
    -- A zero blend is a true fast path: do not invoke the bundled network,
    -- provider callbacks, cache formatting, or protected-call overhead per node.
    if blend > 0 then
        local neural = getNNUEWhiteScore(s)
        if neural ~= nil then
            score = score * (1 - blend) + neural * blend
        end
    end

    -- Tempo keeps the evaluator from treating equivalent side-to-move positions
    -- as completely interchangeable.
    return score*s.side+8
end

local function insufficientMaterial(s)
    local total=0
    local whiteMinor,blackMinor=0,0
    local whiteBishopColor,blackBishopColor=nil,nil
    local whiteBishops,blackBishops=0,0
    for i=0,127 do
        if on(i) then
            local p=s.b[i]
            if p~="." then
                local kind=lower(p)
                local side=color(p)
                if kind=="p" or kind=="r" or kind=="q" then return false end
                if kind=="b" or kind=="n" then
                    total=total+1
                    if side==1 then whiteMinor=whiteMinor+1 else blackMinor=blackMinor+1 end
                    if kind=="b" then
                        local squareColor=((i%16)+math.floor(i/16))%2
                        if side==1 then whiteBishops=whiteBishops+1; whiteBishopColor=squareColor
                        else blackBishops=blackBishops+1; blackBishopColor=squareColor end
                    end
                end
            end
        end
    end
    if total<=1 then return true end
    -- K+B versus K+B is a dead draw when both bishops are confined to the
    -- same square color. Do not generalize this to two bishops versus a bare king.
    return total==2 and whiteMinor==1 and blackMinor==1
        and whiteBishops==1 and blackBishops==1
        and whiteBishopColor==blackBishopColor
end

local function hasLegalEnPassant(s)
    if s.ep < 0 then return false end
    for _, move in ipairs(pseudoMoves(s, false)) do
        if move.ep then
            local child = apply(s, move, true)
            if not inCheck(child, s.side) then return true end
        end
    end
    return false
end

local function zobristPositionKey(s)
    local h1,h2=s.hash1,s.hash2
    -- FIDE repetition identity ignores a nominal EP target unless an actual
    -- legal en-passant capture is available in this position.
    if s.ep>=0 and not hasLegalEnPassant(s) then
        local epKey=ZOBRIST.EnPassant[s.ep]
        h1=bit32.bxor(h1,epKey.a); h2=bit32.bxor(h2,epKey.b)
    end
    return string.format("%08x:%08x",h1,h2)
end

local function repetitionKey(s)
    return zobristPositionKey(s)
end

local function transpositionKey(s)
    -- Halfmove count can change the value of a position under the 50-move rule.
    return zobristPositionKey(s)..":"..tostring(s.half)
end

local function scoreToTT(score,ply)
    if score>MATE-1000 then return score+ply end
    if score< -MATE+1000 then return score-ply end
    return score
end

local function scoreFromTT(score,ply)
    if score>MATE-1000 then return score-ply end
    if score< -MATE+1000 then return score+ply end
    return score
end

local function nonPawnMaterial(s)
    local total=0
    for i=0,127 do
        if on(i) then
            local kind=lower(s.b[i])
            if kind=="n" or kind=="b" or kind=="r" or kind=="q" then
                total=total+(VALUE[kind] or 0)
            end
        end
    end
    return total
end

function Engine.Analyze(fen, options)
    options=type(options) == "table" and options or {}
    local parseOk, root = pcall(parseFEN, fen)
    if not parseOk or type(root) ~= "table" then
        return nil, tostring(root or "invalid FEN")
    end
    -- Public API limits are hard-capped so a malformed caller cannot request
    -- unbounded depth, nodes, or wall time on a mobile client.
    local maxDepth=math.clamp(math.floor(tonumber(options.Depth) or 4),1,20)
    local nodeLimit=math.clamp(math.floor(tonumber(options.NodeLimit) or 350000),1000,6000000)
    local nodes=0
    local tt={}
    local usePersistentTT = options.UsePersistentTT ~= false
    local killers=SearchHeuristics.Killers
    local history=SearchHeuristics.History
    local counterMoves=SearchHeuristics.CounterMoves
    local repetitionCounts={}
    SearchHeuristics.Searches=SearchHeuristics.Searches+1
    if SearchHeuristics.Searches%12==0 then
        for key,value in pairs(history) do
            local aged=math.floor(value*0.78)
            if aged<2 then history[key]=nil else history[key]=aged end
        end
        for ply in pairs(killers) do
            if type(ply)~="number" or ply>64 then killers[ply]=nil end
        end
    end
    -- HistoryFens must contain positions before the current root position.
    -- This lets the local engine reason about repetition across the actual game,
    -- rather than only repetitions discovered inside its current search tree.
    if type(options.HistoryFens) == "table" then
        for _, historicalFen in ipairs(options.HistoryFens) do
            if type(historicalFen) == "string" then
                local historyOk, historyState = pcall(parseFEN, historicalFen)
                if not historyOk or type(historyState) ~= "table" then
                    return nil, "invalid HistoryFens entry: " .. tostring(historyState)
                end
                local historyKey = repetitionKey(historyState)
                repetitionCounts[historyKey] = (repetitionCounts[historyKey] or 0) + 1
            else
                return nil, "HistoryFens entries must be FEN strings"
            end
        end
    end
    local rootRepetitionKey = repetitionKey(root)
    repetitionCounts[rootRepetitionKey] = (repetitionCounts[rootRepetitionKey] or 0) + 1
    local rootRepetitionCount = repetitionCounts[rootRepetitionKey] or 1
    local repetitionPairs=0
    for _,count in pairs(repetitionCounts) do if count>=2 then repetitionPairs=repetitionPairs+1 end end
    local repetitionMarker=0
    local stopped=false
    local startedAt=os.clock()
    local timeLimitMs=math.clamp(tonumber(options.TimeLimitMs) or 1800,25,30000)
    local nextTimeCheckNode=0
    local metrics={QNodes=0,TTProbes=0,TTHits=0,LocalTTHits=0,PersistentTTHits=0,
        TTCutoffs=0,NullAttempts=0,NullCutoffs=0,NullVerificationSearches=0,
        BetaCutoffs=0,LMRReductions=0,LMRResearches=0,PVSResearches=0,
        SacrificeExtensions=0,QQuietChecks=0}

    local function stopIfNeeded()
        if stopped then return true end
        if nodes>=nodeLimit then
            stopped=true
            return true
        end
        if nodes<nextTimeCheckNode then return false end
        nextTimeCheckNode=nodes+64
        if (os.clock()-startedAt)*1000>=timeLimitMs then
            stopped=true
            return true
        end
        return false
    end

    local function qsearch(s,alpha,beta,ply,qply,includeQuietChecks)
        qply=qply or 0
        nodes=nodes+1
        metrics.QNodes=metrics.QNodes+1
        local stand=evaluate(s)
        if stopIfNeeded() then return stand end
        local checkedNow=inCheck(s,s.side)
        local moves
        if checkedNow or (includeQuietChecks and qply<3) then
            local allMoves=legalMoves(s,false)
            if checkedNow and #allMoves==0 then return -MATE+ply end
            if not checkedNow and #allMoves==0 then return 0 end
            if checkedNow then
                moves=allMoves
            else
                moves={}
                for _,candidate in ipairs(allMoves) do
                    local isCapture=s.b[candidate.to]~="." or candidate.ep==true
                    if isCapture or candidate.promo then
                        moves[#moves+1]=candidate
                    else
                        local child=apply(s,candidate)
                        if inCheck(child,child.side) then
                            moves[#moves+1]=candidate
                            metrics.QQuietChecks=(metrics.QQuietChecks or 0)+1
                        end
                    end
                end
            end
        else
            moves=legalMoves(s,true)
            if #moves==0 and not hasLegalMove(s) then return 0 end
        end

        local repCount = repetitionCounts[repetitionKey(s)] or 0
        local automaticDraw = s.half>=150 or repCount>=5 or insufficientMaterial(s)
        if automaticDraw then
            if repCount>=5 then repetitionMarker=repetitionMarker+1 end
            return 0
        end
        local claimableDraw = s.half>=100 or repCount>=3
        if repCount>=2 then repetitionMarker=repetitionMarker+1 end
        if claimableDraw and alpha<0 then alpha=0 end

        if not checkedNow then
            if stand>=beta then return beta end
            if stand>alpha then alpha=stand end
        elseif claimableDraw and alpha>=beta then
            return alpha
        end
        -- Bound rare checking-evasion chains without ever evaluating a king that
        -- is still in check as though the side could simply pass.
        if ply>=24 then
            if not checkedNow then return math.max(stand, claimableDraw and 0 or -INF) end
            local bestEvasion = claimableDraw and 0 or -INF
            for _, evasion in ipairs(moves) do
                local child = apply(s, evasion)
                local score = -evaluate(child)
                if score > bestEvasion then bestEvasion = score end
            end
            return bestEvasion > -INF and bestEvasion or (-MATE + ply)
        end
        sortSearchMoves(s,moves,nil,killers,history,ply,counterMoves,nil)
        for _,m in ipairs(moves) do
            local child=apply(s,m)
            local childKey=repetitionKey(child)
            local priorCount=repetitionCounts[childKey] or 0
            repetitionCounts[childKey]=priorCount+1
            if priorCount==1 then repetitionPairs=repetitionPairs+1 end
            if priorCount>=1 then repetitionMarker=repetitionMarker+1 end
            local wasCapture=s.b[m.to]~="." or m.ep==true
            local score=-qsearch(child,-beta,-alpha,ply+1,qply+1,wasCapture or checkedNow)
            repetitionCounts[childKey]=repetitionCounts[childKey]-1
            if priorCount==1 then repetitionPairs=repetitionPairs-1 end
            if repetitionCounts[childKey]<=0 then repetitionCounts[childKey]=nil end
            if stopped then return alpha end
            if score>=beta then return beta end
            if score>alpha then alpha=score end
        end
        return alpha
    end

    local search
    search=function(s,depth,alpha,beta,ply,allowNull,previousMove,checkExtensionCount)
        nodes=nodes+1
        if stopIfNeeded() then return evaluate(s),nil end
        local key=transpositionKey(s)
        local repKey=repetitionKey(s)
        local repCount=repetitionCounts[repKey] or 0
        local checkedNow=inCheck(s,s.side)
        local repetitionMarkerAtEntry=repetitionMarker
        -- Fivefold repetition and the 75-move rule are automatic draws. A
        -- threefold repetition or 50-move threshold is only a claim option.
        if s.half>=150 or repCount>=5 then
            local terminalMoves=legalMoves(s,false)
            if #terminalMoves==0 then return checkedNow and (-MATE+ply) or 0,nil end
            if repCount>=5 then repetitionMarker=repetitionMarker+1 end
            return 0,nil
        end
        if insufficientMaterial(s) then return 0,nil end
        local claimableDraw=s.half>=100 or repCount>=3
        if repCount>=2 then repetitionMarker=repetitionMarker+1 end
        if depth<=0 then
            return qsearch(s,alpha,beta,ply,0,previousMove and previousMove._wasCapture==true),nil
        end

        checkExtensionCount = checkExtensionCount or 0
        if checkedNow and depth > 0 and checkExtensionCount < 2 and ply < 40 then
            depth = depth + 1
            checkExtensionCount = checkExtensionCount + 1
        end
        -- Null-move pruning is disabled in check and in low-material endings,
        -- where passing can create false zugzwang cutoffs.
        if allowNull~=false and depth>=3 and not checkedNow and s.half<90
        and nonPawnMaterial(s)>1800 then
            metrics.NullAttempts=metrics.NullAttempts+1
            local nullState=cloneState(s)
            nullState.side=-s.side
            nullState.ep=-1
            nullState.half=s.half+1
            nullState.ply=s.ply+1
            nullState.hash1=bit32.bxor(s.hash1,ZOBRIST.Side.a)
            nullState.hash2=bit32.bxor(s.hash2,ZOBRIST.Side.b)
            if s.ep>=0 then
                local epKey=ZOBRIST.EnPassant[s.ep]
                nullState.hash1=bit32.bxor(nullState.hash1,epKey.a)
                nullState.hash2=bit32.bxor(nullState.hash2,epKey.b)
            end
            local reduction=2+math.floor(depth/4)
            local nullScore=-search(nullState,depth-1-reduction,-beta,-beta+1,ply+1,false,nil,checkExtensionCount)
            if stopped then return evaluate(s),nil end
            if nullScore>=beta then
                metrics.NullCutoffs=metrics.NullCutoffs+1
                -- A verification search reduces false cutoffs in zugzwang-prone
                -- positions where a null move looks deceptively strong.
                if depth>=6 then
                    metrics.NullVerificationSearches=metrics.NullVerificationSearches+1
                    local verifyScore=search(s,depth-1-reduction,beta-1,beta,ply,false,previousMove,checkExtensionCount)
                    if stopped then return evaluate(s),nil end
                    if verifyScore>=beta then return beta,nil end
                else
                    return beta,nil
                end
            end
        end

        metrics.TTProbes=metrics.TTProbes+1
        local repetitionSensitive=repetitionPairs>0 or repCount>=2
        local localEntry=repetitionSensitive and nil or tt[key]
        local persistentEntry=(not repetitionSensitive and not localEntry and usePersistentTT) and PersistentTT[key] or nil
        local entry=localEntry or persistentEntry
        if entry and entry.signature and entry.signature ~= fenKey(s) then entry=nil end
        if entry then
            metrics.TTHits=metrics.TTHits+1
            if localEntry then metrics.LocalTTHits=metrics.LocalTTHits+1
            else metrics.PersistentTTHits=metrics.PersistentTTHits+1 end
        end
        local ttScore=entry and scoreFromTT(entry.score,ply) or nil
        local originalAlpha=alpha
        local originalBeta=beta
        -- Always search the root for a concrete best move; a transposition-table
        -- score alone must not leave the root move nil after iterative deepening.
        if entry and ply > 0 and entry.depth>=depth then
            if entry.flag=="exact" then
                metrics.TTCutoffs=metrics.TTCutoffs+1
                return ttScore,nil
            end
            if entry.flag=="lower" and ttScore>alpha then alpha=ttScore end
            if entry.flag=="upper" and ttScore<beta then beta=ttScore end
            if alpha>=beta then
                metrics.TTCutoffs=metrics.TTCutoffs+1
                return ttScore,nil
            end
        end

        local moves=legalMoves(s,false)
        if #moves==0 then
            if checkedNow then return -MATE+ply,nil end
            return 0,nil
        end
        -- A claimable draw is an optional action worth zero, not an automatic
        -- terminal result. Search continues when a winning continuation exists.
        if claimableDraw then
            if alpha<0 then alpha=0 end
            if alpha>=beta then return alpha,nil end
        end

        sortSearchMoves(s,moves,entry and entry.move,killers,history,ply,counterMoves,previousMove)
        local best,bestMove=claimableDraw and 0 or -INF,nil
        local moveNumber=0
        for _,m in ipairs(moves) do
            moveNumber=moveNumber+1
            local child=apply(s,m)
            local childKey=repetitionKey(child)
            local priorCount=repetitionCounts[childKey] or 0
            repetitionCounts[childKey]=priorCount+1
            if priorCount==1 then repetitionPairs=repetitionPairs+1 end
            if priorCount>=1 then repetitionMarker=repetitionMarker+1 end

            local quiet=s.b[m.to]=="." and not m.ep and not m.promo
            m._wasCapture=s.b[m.to]~="." or m.ep==true
            local givesCheck=inCheck(child,child.side)
            local score
            if moveNumber==1 then
                score=-search(child,depth-1,-beta,-alpha,ply+1,true,m,checkExtensionCount)
            else
                local movingKind=lower(s.b[m.from])
                local exposedSacrifice=quiet and (VALUE[movingKind] or 0)>=300
                    and attacked(child,m.to,child.side)
                    and not attacked(child,m.to,s.side)
                local reduced=depth>=3 and moveNumber>=4 and quiet
                    and not checkedNow and not givesCheck and not exposedSacrifice
                if reduced then metrics.LMRReductions=metrics.LMRReductions+1 end
                local searchDepth=reduced and (depth-2) or (depth-1)
                if exposedSacrifice and depth>=4 and ply<10 then
                    searchDepth=searchDepth+1
                    metrics.SacrificeExtensions=(metrics.SacrificeExtensions or 0)+1
                end
                score=-search(child,searchDepth,-alpha-1,-alpha,ply+1,true,m,checkExtensionCount)
                if not stopped and reduced and score>alpha then
                    metrics.LMRResearches=metrics.LMRResearches+1
                    score=-search(child,depth-1,-alpha-1,-alpha,ply+1,true,m,checkExtensionCount)
                end
                if not stopped and score>alpha and score<beta then
                    metrics.PVSResearches=metrics.PVSResearches+1
                    score=-search(child,depth-1,-beta,-alpha,ply+1,true,m,checkExtensionCount)
                end
            end

            repetitionCounts[childKey]=repetitionCounts[childKey]-1
            if priorCount==1 then repetitionPairs=repetitionPairs-1 end
            if repetitionCounts[childKey]<=0 then repetitionCounts[childKey]=nil end
            if stopped then return best==-INF and evaluate(s) or best,bestMove end

            if score>best then best,bestMove=score,m end
            if score>alpha then alpha=score end
            if alpha>=beta then
                metrics.BetaCutoffs=metrics.BetaCutoffs+1
                if quiet then
                    killers[ply]=killers[ply] or {}
                    if killers[ply][1]~=uci(m) then
                        killers[ply][2]=killers[ply][1]
                        killers[ply][1]=uci(m)
                    end
                    local hkey=tostring(s.side)..":"..tostring(m.from)..":"..tostring(m.to)
                    history[hkey]=math.min(20000,(history[hkey] or 0)+depth*depth*16)
                    if previousMove then
                        local priorKey=tostring(-s.side)..":"..tostring(previousMove.from)
                            ..":"..tostring(previousMove.to)..":"..tostring(previousMove.promo or "")
                        counterMoves[priorKey]=uci(m)
                    end
                end
                break
            end
        end

        local flag="exact"
        if best<=originalAlpha then flag="upper" elseif best>=originalBeta then flag="lower" end
        local stored={depth=depth,score=scoreToTT(best,ply),move=bestMove and uci(bestMove) or nil,
            flag=flag,signature=fenKey(s)}
        -- Repetition draws depend on the path, not just this board key. Avoid
        -- caching a parent score if one of its searched branches used that rule.
        if repetitionMarker==repetitionMarkerAtEntry and repetitionPairs==0 and repCount<2 then
            local localPrior=tt[key]
            if not localPrior or depth >= (tonumber(localPrior.depth) or 0) or flag == "exact" then
                tt[key]=stored
            end
            -- Persist only non-mate scores, and keep a deeper entry when one exists.
            if usePersistentTT and math.abs(best)<MATE-1000 then
                local prior=PersistentTT[key]
                if not prior or (tonumber(prior.depth) or 0)<=depth then
                    if not prior then table.insert(PersistentTTOrder,key) end
                    PersistentTT[key]=stored
                end
                while #PersistentTTOrder>PERSISTENT_TT_LIMIT do
                    local old=table.remove(PersistentTTOrder,1)
                    PersistentTT[old]=nil
                end
            end
        end
        return best,bestMove
    end

    local rootMoves=legalMoves(root,false)
    if #rootMoves==0 then
        local checkedRoot=inCheck(root,root.side)
        return {BestMove=nil,Score=checkedRoot and -MATE or 0,
            ScorePawns=checkedRoot and -MATE/100 or 0,Depth=0,Nodes=0,
            TimeMs=(os.clock()-startedAt)*1000,NodesPerSecond=0,Metrics=metrics,PV={},Stopped=false,
            IsCheckmate=checkedRoot,IsDraw=not checkedRoot}
    end
    if insufficientMaterial(root) or root.half>=150 or rootRepetitionCount>=5 then
        return {BestMove=nil,Score=0,ScorePawns=0,Depth=0,Nodes=0,
            TimeMs=(os.clock()-startedAt)*1000,NodesPerSecond=0,Metrics=metrics,PV={},Stopped=false,
            IsCheckmate=false,IsDraw=true,AutomaticDraw=true,
            DrawReason=insufficientMaterial(root) and "insufficient material"
                or (root.half>=150 and "75-move automatic draw" or "fivefold repetition")}
    end
    local rootClaimType = root.half>=100 and "50-move rule"
        or (rootRepetitionCount>=3 and "threefold repetition" or nil)
    local rootClaimable = rootClaimType ~= nil

    local bestMove,bestScore=nil,0
    local completedDepth=0
    for depth=1,maxDepth do
        local alpha,beta=-INF,INF
        local score,m
        if depth>=3 and completedDepth>0 then
            local window=40
            repeat
                alpha=math.max(-INF,bestScore-window)
                beta=math.min(INF,bestScore+window)
                score,m=search(root,depth,alpha,beta,0,true,nil,0)
                if stopped or (score>alpha and score<beta) then break end
                if window>=INF then break end
                window=math.min(INF,window*2)
            until false
            if not stopped and (score<=alpha or score>=beta) then
                score,m=search(root,depth,-INF,INF,0,true,nil,0)
            end
        else
            score,m=search(root,depth,alpha,beta,0,true,nil,0)
        end
        if stopped then break end
        if m then bestMove=m; bestScore=score
        elseif rootClaimable and score>=0 then bestScore=0 end
        completedDepth=depth
    end
    if not bestMove then
        local moves=legalMoves(root,false)
        local fallbackScore=-INF
        -- If the time/node budget expires before depth one completes, rank legal
        -- fallbacks by terminal-aware evaluation, not capture-order alone.
        for _,candidate in ipairs(moves) do
            local child=apply(root,candidate)
            local childMoves=legalMoves(child,false)
            local childCheck=inCheck(child,child.side)
            local childScore
            if #childMoves==0 then
                childScore=childCheck and (MATE-1) or 0
            else
                local childKey=repetitionKey(child)
                local childOccurrences=(repetitionCounts[childKey] or 0)+1
                if child.half>=150 or childOccurrences>=5 or insufficientMaterial(child) then
                    childScore=0
                else
                    childScore=-evaluate(child)
                    if child.half>=100 or childOccurrences>=3 then
                        childScore=math.min(childScore,0)
                    end
                end
            end
            if childScore>fallbackScore then
                fallbackScore=childScore
                bestMove=candidate
            end
        end
        if bestMove and not rootClaimable then bestScore=fallbackScore end
    end
    local pv={}
    if bestMove then
        local s=apply(root,bestMove)
        pv[1]=uci(bestMove)
        for _=2,math.max(1,completedDepth) do
            local nodeKey=transpositionKey(s)
            local e=tt[nodeKey] or (usePersistentTT and PersistentTT[nodeKey] or nil)
            if e and e.signature and e.signature ~= fenKey(s) then e=nil end
            if not e or not e.move then break end
            local found
            for _,m in ipairs(legalMoves(s,false)) do if uci(m)==e.move then found=m; break end end
            if not found then break end
            pv[#pv+1]=uci(found)
            s=apply(s,found)
        end
    end
    local elapsedMs=(os.clock()-startedAt)*1000
    return {
        BestMove=bestMove and uci(bestMove) or nil,
        Score=bestScore,
        ScorePawns=bestScore/100,
        Depth=completedDepth,
        Nodes=nodes,
        TimeMs=elapsedMs,
        NodesPerSecond=elapsedMs>0 and math.floor(nodes/(elapsedMs/1000)) or 0,
        Metrics=metrics,
        PV=pv,
        Stopped=stopped,
        IsCheckmate=false,
        HasForcedMate=math.abs(bestScore)>=MATE-1000,
        -- Mate is reported from White's POV, matching the outer Stockfish result schema.
        -- Search scores are from the root side-to-move POV and encode MATE - ply.
        Mate=(math.abs(bestScore)>=MATE-1000)
            and ((bestScore>0 and 1 or -1) * root.side * math.max(1,math.ceil((MATE-math.abs(bestScore))/2)))
            or nil,
        MateDistancePlies=(math.abs(bestScore)>=MATE-1000) and (MATE-math.abs(bestScore)) or nil,
        IsDraw=(bestMove==nil and not inCheck(root,root.side))
            or (insufficientMaterial(root) or root.half>=150 or rootRepetitionCount>=5),
        AutomaticDraw=false,
        ClaimAvailable=rootClaimable,
        ClaimType=rootClaimType,
        ShouldClaimDraw=rootClaimable and completedDepth>0 and bestScore<=0,
    }
end

-- Independent local baseline engine: separate material/positional evaluator,
-- plain alpha-beta search, its own quiescence and per-call transposition table.
-- It shares only the verified chess-rules / legal-move core with RoBot PVS.
function Engine.AnalyzeIndependent(fen, options)
    options=type(options)=="table" and options or {}
    local ok,root=pcall(parseFEN,fen)
    if not ok then return nil,tostring(root) end
    local maxDepth=math.clamp(math.floor(tonumber(options.Depth) or 3),1,7)
    local nodeLimit=math.clamp(math.floor(tonumber(options.NodeLimit) or 5000),1000,160000)
    local timeLimitMs=math.clamp(tonumber(options.TimeLimitMs) or 180,25,3000)
    local startedAt=os.clock()
    local nodes,qnodes,ttHits,cutoffs=0,0,0,0
    local stopped=false
    local INF,MATE=1000000,900000
    local values={p=100,n=315,b=330,r=500,q=900,k=20000}
    local tt,repetition={},{}
    if type(options.HistoryFens)=="table" then
        for _,historyFen in ipairs(options.HistoryFens) do
            if type(historyFen)=="string" then
                local historyOk,historyState=pcall(parseFEN,historyFen)
                if not historyOk or type(historyState)~="table" then
                    return nil,"invalid HistoryFens entry: "..tostring(historyState)
                end
                local historyKey=zobristPositionKey(historyState)
                repetition[historyKey]=(repetition[historyKey] or 0)+1
            else
                return nil,"HistoryFens entries must be FEN strings"
            end
        end
    end
    local repetitionPairs=0
    for _,count in pairs(repetition) do if count>=2 then repetitionPairs=repetitionPairs+1 end end
    local repetitionMarker=0
    local function whiteEval(s)
        local score,nonKing=0,0
        local pawns={[1]={},[-1]={}}
        local pawnFiles={[1]={},[-1]={}}
        local rooks={[1]={},[-1]={}}
        local bishops={[1]=0,[-1]=0}
        local wk,bk=nil,nil
        for square=0,127 do
            if on(square) then
                local p=s.b[square]
                if p~="." then
                    local side=color(p)
                    local kind=lower(p)
                    local row=math.floor(square/16)
                    local file=square%16
                    local val=values[kind] or 0
                    score=score+side*val
                    if kind~="k" then nonKing=nonKing+val end
                    if kind=="p" then
                        pawns[side][#pawns[side]+1]=square
                        pawnFiles[side][file]=(pawnFiles[side][file] or 0)+1
                        local advance=side==1 and (6-row) or (row-1)
                        score=score+side*(advance*5+math.max(0,3-math.abs(3.5-file))*2)
                    elseif kind=="n" or kind=="b" then
                        local center=7-(math.abs(3.5-file)+math.abs(3.5-row))
                        score=score+side*center*(kind=="n" and 7 or 4)
                        if kind=="b" then bishops[side]=bishops[side]+1 end
                    elseif kind=="r" then
                        rooks[side][#rooks[side]+1]=square
                        local seventh=(side==1 and row==1) or (side==-1 and row==6)
                        if seventh then score=score+side*18 end
                    elseif kind=="k" then
                        if side==1 then wk=square else bk=square end
                    end
                end
            end
        end
        for _,side in ipairs({1,-1}) do
            local files=pawnFiles[side]
            for file,count in pairs(files) do
                if count>1 then score=score-side*(count-1)*13 end
                if (files[file-1] or 0)==0 and (files[file+1] or 0)==0 then score=score-side*10*count end
            end
            for _,sq in ipairs(pawns[side]) do
                local file=sq%16
                local row=math.floor(sq/16)
                local passed=true
                for _,enemy in ipairs(pawns[-side]) do
                    local ef=enemy%16
                    local er=math.floor(enemy/16)
                    if math.abs(ef-file)<=1 and ((side==1 and er<row) or (side==-1 and er>row)) then
                        passed=false; break
                    end
                end
                if passed then
                    local advance=side==1 and (6-row) or (row-1)
                    score=score+side*(18+advance*advance*5)
                end
            end
            if bishops[side]>=2 then score=score+side*24 end
            for _,rookSq in ipairs(rooks[side]) do
                local file=rookSq%16
                if (pawnFiles[side][file] or 0)==0 then
                    score=score+side*((pawnFiles[-side][file] or 0)==0 and 18 or 9)
                end
            end
        end
        local function kingTerm(side,square)
            if not square then return 0 end
            local row=math.floor(square/16); local file=square%16
            if nonKing>2500 then
                local shieldRow=row+(side==1 and -1 or 1)
                local shield=0
                for df=-1,1 do
                    local target=shieldRow*16+file+df
                    if on(target) and s.b[target]==(side==1 and "P" or "p") then shield=shield+1 end
                end
                return shield*11-(math.abs(file-3.5)*3)
            end
            return (7-math.abs(3.5-file)-math.abs(3.5-row))*10
        end
        score=score+kingTerm(1,wk)-kingTerm(-1,bk)
        return score*s.side+7
    end
    local function moveScore(s,m,ttMove)
        local move=uci(m)
        if move==ttMove then return 1000000 end
        local victim=s.b[m.to]
        local attacker=s.b[m.from]
        local score=0
        if victim~="." then score=score+10000+(values[lower(victim)] or 0)*10-(values[lower(attacker)] or 0) end
        if m.ep then score=score+10100 end
        if m.promo then score=score+8000+(values[m.promo] or 0) end
        score=score+(3-math.abs(3.5-(m.to%16)))*3
        return score
    end
    local function tick()
        nodes=nodes+1
        if nodes>=nodeLimit or ((nodes%128)==0 and (os.clock()-startedAt)*1000>=timeLimitMs) then
            stopped=true
        end
    end
    local function qsearch(s,alpha,beta,ply,qply)
        tick(); qnodes=qnodes+1
        local check=inCheck(s,s.side)
        local moves=legalMoves(s,not check)
        if check and #moves==0 then return -MATE+ply end
        if not check and #moves==0 and not hasLegalMove(s) then return 0 end
        local repetitionKeyNow=zobristPositionKey(s)
        local occurrences=repetition[repetitionKeyNow] or 0
        if occurrences>=2 then repetitionMarker=repetitionMarker+1 end
        local automaticDraw=s.half>=150 or occurrences>=5 or insufficientMaterial(s)
        if automaticDraw then return 0 end
        local claimableDraw=s.half>=100 or occurrences>=3
        local stand=whiteEval(s)
        if stopped then return stand end
        if not check then
            local baseline=claimableDraw and math.max(stand,0) or stand
            if baseline>=beta then return beta end
            if baseline>alpha then alpha=baseline end
        elseif claimableDraw and alpha<0 then
            alpha=0
            if alpha>=beta then return alpha end
        end
        if qply>=10 then
            if not check then return claimableDraw and math.max(stand,0) or stand end
            local best=claimableDraw and 0 or -INF
            for _,evasion in ipairs(moves) do
                local child=apply(s,evasion)
                local score=-whiteEval(child)
                if score>best then best=score end
            end
            return best>-INF and best or (-MATE+ply)
        end
        table.sort(moves,function(a,b) return moveScore(s,a,nil)>moveScore(s,b,nil) end)
        for _,m in ipairs(moves) do
            local child=apply(s,m)
            local key=zobristPositionKey(child)
            local priorCount=repetition[key] or 0
            repetition[key]=priorCount+1
            if priorCount==1 then repetitionPairs=repetitionPairs+1 end
            if priorCount>=1 then repetitionMarker=repetitionMarker+1 end
            local score=-qsearch(child,-beta,-alpha,ply+1,qply+1)
            repetition[key]=repetition[key]-1
            if priorCount==1 then repetitionPairs=repetitionPairs-1 end
            if repetition[key]<=0 then repetition[key]=nil end
            if stopped then break end
            if score>=beta then return beta end
            if score>alpha then alpha=score end
        end
        return alpha
    end
    local function search(s,depth,alpha,beta,ply)
        tick()
        if stopped then return whiteEval(s),nil end
        local positionKey=zobristPositionKey(s)
        local occurrences=repetition[positionKey] or 0
        local repetitionMarkerAtEntry=repetitionMarker
        if occurrences>=2 then repetitionMarker=repetitionMarker+1 end
        local inCheckNow=inCheck(s,s.side)
        if s.half>=150 or occurrences>=5 then
            local terminalMoves=legalMoves(s,false)
            if #terminalMoves==0 then return inCheckNow and (-MATE+ply) or 0,nil end
            return 0,nil
        end
        if insufficientMaterial(s) then return 0,nil end
        local claimableDraw=s.half>=100 or occurrences>=3
        if depth<=0 then return qsearch(s,alpha,beta,ply,0),nil end
        local key=positionKey..":"..tostring(s.half)
        local repetitionSensitive=repetitionPairs>0 or occurrences>=2
        local entry=repetitionSensitive and nil or tt[key]
        local ttMove=entry and entry.move or nil
        local originalAlpha=alpha
        local originalBeta=beta
        if entry and entry.depth>=depth then
            ttHits=ttHits+1
            if entry.flag=="exact" then return entry.score,nil end
            if entry.flag=="lower" and entry.score>alpha then alpha=entry.score end
            if entry.flag=="upper" and entry.score<beta then beta=entry.score end
            if alpha>=beta then return entry.score,nil end
        end
        local moves=legalMoves(s,false)
        if #moves==0 then return inCheckNow and (-MATE+ply) or 0,nil end
        if claimableDraw and alpha<0 then alpha=0 end
        if claimableDraw and alpha>=beta then return alpha,nil end
        table.sort(moves,function(a,b) return moveScore(s,a,ttMove)>moveScore(s,b,ttMove) end)
        local best,bestMove=claimableDraw and 0 or -INF,nil
        for _,m in ipairs(moves) do
            local child=apply(s,m)
            local childKey=zobristPositionKey(child)
            local priorCount=repetition[childKey] or 0
            repetition[childKey]=priorCount+1
            if priorCount==1 then repetitionPairs=repetitionPairs+1 end
            if priorCount>=1 then repetitionMarker=repetitionMarker+1 end
            local score=-search(child,depth-1,-beta,-alpha,ply+1)
            repetition[childKey]=repetition[childKey]-1
            if priorCount==1 then repetitionPairs=repetitionPairs-1 end
            if repetition[childKey]<=0 then repetition[childKey]=nil end
            if stopped then break end
            if score>best then best,bestMove=score,m end
            if score>alpha then alpha=score end
            if alpha>=beta then cutoffs=cutoffs+1; break end
        end
        if best==-INF then best=whiteEval(s) end
        if not stopped and repetitionMarker==repetitionMarkerAtEntry
            and repetitionPairs==0 and occurrences<2 and math.abs(best)<MATE-1000 then
            local flag=best<=originalAlpha and "upper" or (best>=originalBeta and "lower" or "exact")
            tt[key]={depth=depth,score=best,move=bestMove and uci(bestMove) or nil,flag=flag}
        end
        return best,bestMove
    end
    local rootKey=zobristPositionKey(root)
    local priorRootOccurrences=repetition[rootKey] or 0
    repetition[rootKey]=priorRootOccurrences+1
    if priorRootOccurrences==1 then repetitionPairs=repetitionPairs+1 end
    local rootOccurrences=repetition[rootKey] or 1
    local rootMoves=legalMoves(root,false)
    if #rootMoves==0 then
        local check=inCheck(root,root.side)
        return {BestMove=nil,Score=check and -MATE or 0,Depth=0,Nodes=0,PV={},EngineName="RoBot Independent AlphaBeta",IsCheckmate=check,IsDraw=not check}
    end
    if root.half>=150 or rootOccurrences>=5 or insufficientMaterial(root) then
        return {BestMove=nil,Score=0,ScorePawns=0,Depth=0,Nodes=0,QNodes=0,PV={},Stopped=false,
            EngineName="RoBot Independent AlphaBeta",IsCheckmate=false,IsDraw=true,AutomaticDraw=true,
            DrawReason=insufficientMaterial(root) and "insufficient material"
                or (root.half>=150 and "75-move automatic draw" or "fivefold repetition")}
    end
    local rootClaimType=root.half>=100 and "50-move rule"
        or (rootOccurrences>=3 and "threefold repetition" or nil)
    local rootClaimable=rootClaimType~=nil
    local bestMove,bestScore,completedDepth=nil,0,0
    for depth=1,maxDepth do
        local score,move=search(root,depth,-INF,INF,0)
        if stopped then break end
        if move then bestMove,bestScore=move,score
        elseif rootClaimable and score>=0 then bestScore=0 end
        completedDepth=depth
    end
    if not bestMove then
        local fallbackScore=-INF
        -- Budget-exhausted fallback still checks for terminal mates/draws and
        -- avoids choosing solely by capture/promotion ordering.
        for _,candidate in ipairs(rootMoves) do
            local child=apply(root,candidate)
            local childMoves=legalMoves(child,false)
            local childCheck=inCheck(child,child.side)
            local childScore
            if #childMoves==0 then
                childScore=childCheck and (MATE-1) or 0
            else
                local childKey=zobristPositionKey(child)
                local childOccurrences=(repetition[childKey] or 0)+1
                if child.half>=150 or childOccurrences>=5 or insufficientMaterial(child) then
                    childScore=0
                else
                    childScore=-whiteEval(child)
                    if child.half>=100 or childOccurrences>=3 then childScore=math.min(childScore,0) end
                end
            end
            if childScore>fallbackScore then
                fallbackScore=childScore
                bestMove=candidate
            end
        end
        if bestMove and not rootClaimable then bestScore=fallbackScore end
    end
    local pv={}
    local cursor=apply(root,bestMove)
    pv[1]=uci(bestMove)
    for _=2,completedDepth do
        local entry=tt[zobristPositionKey(cursor)..":"..tostring(cursor.half)]
        if not entry or not entry.move then break end
        local found
        for _,candidate in ipairs(legalMoves(cursor,false)) do
            if uci(candidate)==entry.move then found=candidate; break end
        end
        if not found then break end
        pv[#pv+1]=uci(found)
        cursor=apply(cursor,found)
    end
    local elapsed=(os.clock()-startedAt)*1000
    return {BestMove=bestMove and uci(bestMove) or nil,Score=bestScore,ScorePawns=bestScore/100,
        Depth=completedDepth,Nodes=nodes,QNodes=qnodes,TimeMs=elapsed,
        NodesPerSecond=elapsed>0 and math.floor(nodes/(elapsed/1000)) or 0,PV=pv,Stopped=stopped,
        EngineName="RoBot Independent AlphaBeta",SearchType="plain alpha-beta + independent material/pawn/king evaluator",
        Mate=(math.abs(bestScore)>=MATE-1000)
            and ((bestScore>0 and 1 or -1)*root.side*math.max(1,math.ceil((MATE-math.abs(bestScore))/2)))
            or nil,
        MateDistancePlies=(math.abs(bestScore)>=MATE-1000) and (MATE-math.abs(bestScore)) or nil,
        IsCheckmate=false,
        HasForcedMate=math.abs(bestScore)>=MATE-1000,
        IsDraw=(bestMove==nil and not inCheck(root,root.side)) or root.half>=150
            or rootOccurrences>=5 or insufficientMaterial(root),
        AutomaticDraw=false,ClaimAvailable=rootClaimable,ClaimType=rootClaimType,
        ShouldClaimDraw=rootClaimable and completedDepth>0 and bestScore<=0,
        Metrics={TTHits=ttHits,BetaCutoffs=cutoffs,TTEntries=(function() local n=0; for _ in pairs(tt) do n=n+1 end; return n end)(),
            QNodes=qnodes}}
end

-- Perft recursively counts every legal leaf node. This is intended for
-- developer diagnostics and is not run automatically during normal play.
local function perft(state, depth)
    if depth == 0 then return 1 end
    local moves = legalMoves(state, false)
    if depth == 1 then return #moves end
    local total = 0
    for _, move in ipairs(moves) do
        total = total + perft(apply(state, move, true), depth - 1)
    end
    return total
end

local function perftBounded(state, depth, budget)
    if budget.Stopped then return 0 end
    if budget.Nodes >= budget.NodeLimit then budget.Stopped=true; return 0 end
    budget.Nodes=budget.Nodes+1
    if budget.Nodes%256==0 and (os.clock()-budget.StartedAt)*1000>=budget.TimeLimitMs then
        budget.Stopped=true
        return 0
    end
    if depth==0 then return 1 end
    local moves=legalMoves(state,false)
    if depth==1 then return #moves end
    local total=0
    for _,move in ipairs(moves) do
        total=total+perftBounded(apply(state,move,true),depth-1,budget)
        if budget.Stopped then break end
    end
    return total
end

function Engine.Perft(fen, depth, options)
    depth=tonumber(depth)
    if not depth or depth<0 or depth>6 or depth%1~=0 then
        return nil,"Perft depth must be an integer from 0 to 6"
    end
    options=type(options)=="table" and options or {}
    local nodeLimit=math.clamp(math.floor(tonumber(options.NodeLimit) or 250000),1000,2000000)
    local timeLimitMs=math.clamp(tonumber(options.TimeLimitMs) or 2000,25,10000)
    local ok,state=pcall(parseFEN,fen)
    if not ok then return nil,tostring(state) end
    local budget={Nodes=0,NodeLimit=nodeLimit,TimeLimitMs=timeLimitMs,
        StartedAt=os.clock(),Stopped=false}
    local nodes=perftBounded(state,depth,budget)
    local elapsed=(os.clock()-budget.StartedAt)*1000
    return {Nodes=nodes,Depth=depth,TimeMs=elapsed,Visited=budget.Nodes,
        Complete=not budget.Stopped,NodeLimit=nodeLimit,TimeLimitMs=timeLimitMs,
        Note=budget.Stopped and "partial count: work/time budget reached" or "complete perft count"}
end

function Engine.ValidateHashTransitions(fen, depth)
    depth=math.max(0,math.min(tonumber(depth) or 2,3))
    local ok,root=pcall(parseFEN,fen)
    if not ok then return false,0,tostring(root) end
    local checked,failed=0,0
    local function walk(state,remaining)
        local h1,h2=computeZobrist(state)
        checked=checked+1
        if h1~=state.hash1 or h2~=state.hash2 then failed=failed+1 end
        if remaining<=0 then return end
        for _,move in ipairs(legalMoves(state,false)) do
            walk(apply(state,move,true),remaining-1)
        end
    end
    walk(root,depth)
    return failed==0,checked,failed
end

function Engine.RunPerftSuite(maxDepth)
    maxDepth = math.clamp(math.floor(tonumber(maxDepth) or 3), 1, 4)
    local suite = {
        {Name="Start position", FEN="rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", Expected={20,400,8902,197281}},
        {Name="Kiwipete", FEN="r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1", Expected={48,2039,97862,4085603}},
        {Name="Endgame", FEN="8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1", Expected={14,191,2812,43238}},
        {Name="Promotion tactics", FEN="r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1", Expected={6,264,9467,422333}},
    }
    local report = {Passed=true, Positions={}, MaxDepth=maxDepth, SpecialCases={}}
    for _, item in ipairs(suite) do
        local position = {Name=item.Name, Depths={}, Passed=true}
        local ok, state = pcall(parseFEN, item.FEN)
        if not ok then
            position.Passed=false
            position.Error=tostring(state)
        else
            local hashOk,hashNodes,hashFailures=Engine.ValidateHashTransitions(item.FEN,2)
            position.HashPassed=hashOk
            position.HashNodes=hashNodes
            position.HashFailures=hashFailures
            if not hashOk then position.Passed=false; report.Passed=false end
            for depth=1,maxDepth do
                local actual=perft(state,depth)
                local expected=item.Expected[depth]
                local pass=actual==expected
                position.Depths[#position.Depths+1]={Depth=depth,Expected=expected,Actual=actual,Passed=pass}
                if not pass then position.Passed=false; report.Passed=false end
            end
        end
        if not position.Passed then report.Passed=false end
        report.Positions[#report.Positions+1]=position
    end

    local epFen = "rnbqkbnr/ppp1pppp/8/3pP3/8/8/PPPP1PPP/RNBQKBNR w KQkq d6 0 3"
    -- The rook line becomes open after en passant; moving the f5-pawn is illegal
    -- because it exposes the white king on e5.
    local pinnedEpFen = "4k3/8/8/4KPpr/8/8/8/8 w - g6 0 1"
    local promotionFen = "4k3/P7/8/8/8/8/8/4K3 w - - 0 1"
    local startFen = suite[1].FEN
    local roundTrip = Engine.RoundTripFEN(startFen)
    local customBlackStart="4k3/8/8/8/8/8/8/4K3 b - - 0 17"
    local customPGN=Engine.ExportPGN({StartFEN=customBlackStart,SAN={"Kd3","Kd2"},Result="*"}) or ""
    local impossibleSPRT=Engine.ComputeSPRT(0,10,0,-300,5,0.55)
    local badFENAdjacentDigits=Engine.ValidateFEN("44/8/8/8/8/8/8/4K2k w - - 0 1")
    local badFENZeroFullmove=Engine.ValidateFEN("8/8/8/8/8/8/8/4K2k w - - 0 0")
    local badFENBackrankPawn=Engine.ValidateFEN("P7/8/8/8/8/8/8/4K2k w - - 0 1")
    local badFENCastleRook=Engine.ValidateFEN("4k3/8/8/8/8/8/8/4K3 w K - 0 1")
    local badFENAdjacentKings=Engine.ValidateFEN("8/8/8/8/8/8/4k3/4K3 w - - 0 1")
    local badFENPreviousCheck=Engine.ValidateFEN("4k3/8/8/8/8/8/8/4RK2 w - - 0 1")
    local special = {
        EnPassantLegal = Engine.IsLegalMove(epFen, "e5d6"),
        PinnedEnPassantRejected = not Engine.IsLegalMove(pinnedEpFen, "f5g6"),
        WhiteCastleLegal = Engine.IsLegalMove(suite[2].FEN, "e1g1"),
        PromotionLegal = Engine.IsLegalMove(promotionFen, "a7a8q"),
        FENRoundTrip = roundTrip == startFen,
        RejectAdjacentFENDigits = not badFENAdjacentDigits,
        RejectZeroFullmove = not badFENZeroFullmove,
        RejectBackrankPawn = not badFENBackrankPawn,
        RejectCastlingWithoutRook = not badFENCastleRook,
        RejectAdjacentKings = not badFENAdjacentKings,
        RejectPreviousMoverInCheck = not badFENPreviousCheck,
        CustomBlackToMovePGN = customPGN:find('[SetUp "1"]',1,true)~=nil
            and customPGN:find("17%.%.%. Kd3 18%. Kd2")~=nil,
        RejectIncompatibleSPRTDrawRate = impossibleSPRT==nil,
    }
    report.SpecialCases = special
    local searchOk, searchData = pcall(Engine.Analyze, startFen, {
        Depth=3, NodeLimit=2500, TimeLimitMs=900,
    })
    special.SearchReturnsLegalMove = searchOk and type(searchData) == "table"
        and type(searchData.BestMove) == "string"
        and Engine.IsLegalMove(startFen, searchData.BestMove)
    report.Search = searchOk and type(searchData) == "table" and {
        BestMove=searchData.BestMove, Depth=searchData.Depth, Nodes=searchData.Nodes,
        TimeMs=searchData.TimeMs, Stopped=searchData.Stopped,
    } or {Error=tostring(searchData)}
    Engine.ClearPersistentTT()
    special.PersistentTTClear = Engine.GetPersistentTTStatus().Entries==0
    for _, passed in pairs(special) do
        if not passed then report.Passed = false end
    end
    return report
end

function Engine.RunDrawRuleDiagnostics()
    local claimFen="7k/8/8/8/8/8/8/K5R1 w - - 100 1"
    local autoFen="7k/8/8/8/8/8/8/K5R1 w - - 150 1"
    local mateFen="7k/6Q1/5K2/8/8/8/8/8 b - - 150 1"
    local stalemateFen="7k/5Q2/5K2/8/8/8/8/8 b - - 150 1"
    local repeatedHistory={claimFen,claimFen}
    local fivefoldHistory={autoFen,autoFen,autoFen,autoFen}
    local claim=Engine.Analyze(claimFen,{Depth=1,NodeLimit=1500,TimeLimitMs=120})
    local automatic=Engine.Analyze(autoFen,{Depth=1,NodeLimit=1500,TimeLimitMs=120})
    local mate=Engine.Analyze(mateFen,{Depth=1,NodeLimit=1500,TimeLimitMs=120})
    local stalemate=Engine.Analyze(stalemateFen,{Depth=1,NodeLimit=1500,TimeLimitMs=120})
    local repetition=Engine.Analyze("7k/8/8/8/8/8/8/K5R1 w - - 0 1",{
        Depth=1,NodeLimit=1500,TimeLimitMs=120,HistoryFens={
            "7k/8/8/8/8/8/8/K5R1 w - - 0 1",
            "7k/8/8/8/8/8/8/K5R1 w - - 0 1"}})
    local fivefold=Engine.Analyze("7k/8/8/8/8/8/8/K5R1 w - - 0 1",{
        Depth=1,NodeLimit=1500,TimeLimitMs=120,HistoryFens={
            "7k/8/8/8/8/8/8/K5R1 w - - 0 1",
            "7k/8/8/8/8/8/8/K5R1 w - - 0 1",
            "7k/8/8/8/8/8/8/K5R1 w - - 0 1",
            "7k/8/8/8/8/8/8/K5R1 w - - 0 1"}})
    local invalid,invalidError=Engine.Analyze("not-a-fen",{Depth=1})
    local invalidHistory,invalidHistoryError=Engine.Analyze(claimFen,{Depth=1,HistoryFens={"not-a-fen"}})
    local independentClaim=Engine.AnalyzeIndependent(claimFen,{Depth=1,NodeLimit=1500,TimeLimitMs=120})
    local independentAutomatic=Engine.AnalyzeIndependent(autoFen,{Depth=1,NodeLimit=1500,TimeLimitMs=120})
    local independentMate=Engine.AnalyzeIndependent(mateFen,{Depth=1,NodeLimit=1500,TimeLimitMs=120})
    local independentRepetition=Engine.AnalyzeIndependent("7k/8/8/8/8/8/8/K5R1 w - - 0 1",{
        Depth=1,NodeLimit=1500,TimeLimitMs=120,HistoryFens={
            "7k/8/8/8/8/8/8/K5R1 w - - 0 1",
            "7k/8/8/8/8/8/8/K5R1 w - - 0 1"}})
    local result={
        FiftyMoveIsClaimable=type(claim)=="table" and claim.IsDraw~=true and claim.ClaimAvailable==true
            and claim.ClaimType=="50-move rule" and type(claim.BestMove)=="string",
        SeventyFiveMoveIsAutomatic=type(automatic)=="table" and automatic.IsDraw==true
            and automatic.AutomaticDraw==true and automatic.BestMove==nil,
        CheckmatePrecedesSeventyFiveMove=type(mate)=="table" and mate.IsCheckmate==true,
        StalemateAtSeventyFiveMoveIsDraw=type(stalemate)=="table" and stalemate.IsDraw==true,
        ThreefoldIsClaimable=type(repetition)=="table" and repetition.ClaimAvailable==true
            and repetition.ClaimType=="threefold repetition",
        FivefoldIsAutomatic=type(fivefold)=="table" and fivefold.IsDraw==true
            and fivefold.AutomaticDraw==true,
        InvalidFENReturnsError=invalid==nil and invalidError~=nil,
        InvalidHistoryReturnsError=invalidHistory==nil and invalidHistoryError~=nil,
        IndependentFiftyMoveClaimable=type(independentClaim)=="table"
            and independentClaim.ClaimAvailable==true and independentClaim.IsDraw~=true
            and type(independentClaim.BestMove)=="string",
        IndependentSeventyFiveAutomatic=type(independentAutomatic)=="table"
            and independentAutomatic.AutomaticDraw==true and independentAutomatic.BestMove==nil,
        IndependentMatePrecedesDraw=type(independentMate)=="table" and independentMate.IsCheckmate==true,
        IndependentThreefoldClaimable=type(independentRepetition)=="table"
            and independentRepetition.ClaimAvailable==true and independentRepetition.ClaimType=="threefold repetition",
    }
    result.Passed=true
    for _,passed in pairs(result) do if passed==false then result.Passed=false end end
    return result
end

local function serializeFEN(s)
    local rows={}
    for row=0,7 do
        local parts,empty={},0
        for file=0,7 do
            local piece=s.b[row*16+file]
            if piece=="." then empty=empty+1 else
                if empty>0 then parts[#parts+1]=tostring(empty); empty=0 end
                parts[#parts+1]=piece
            end
        end
        if empty>0 then parts[#parts+1]=tostring(empty) end
        rows[#rows+1]=table.concat(parts)
    end
    local rights=""
    if bit32.band(s.castle,1)~=0 then rights=rights.."K" end
    if bit32.band(s.castle,2)~=0 then rights=rights.."Q" end
    if bit32.band(s.castle,4)~=0 then rights=rights.."k" end
    if bit32.band(s.castle,8)~=0 then rights=rights.."q" end
    if rights=="" then rights="-" end
    local ep=s.ep>=0 and sqName(s.ep) or "-"
    return table.concat(rows,"/")..(s.side==1 and " w " or " b ")
        ..rights.." "..ep.." "..tostring(s.half).." "..tostring(s.full)
end

function Engine.RoundTripFEN(fen)
    local ok,state=pcall(parseFEN,fen)
    if not ok then return nil,tostring(state) end
    return serializeFEN(state)
end

function Engine.ValidateFEN(fen)
    local ok,result=pcall(parseFEN,fen)
    return ok, ok and nil or tostring(result)
end

-- Full legal-move validation for candidates returned by a game-provided engine.
-- This checks king safety, castling, en passant, and promotion against RoBot's
-- own generated legal-move list instead of trusting a UCI-shaped string alone.
function Engine.IsLegalMove(fen, move)
    if type(move) ~= "string" then return false end
    local ok, position = pcall(parseFEN, fen)
    if not ok or type(position) ~= "table" then return false end
    move = string.lower(move)
    if not move:match("^[a-h][1-8][a-h][1-8][qrbn]?$") then return false end
    for _, candidate in ipairs(legalMoves(position, false)) do
        if uci(candidate) == move then return true end
    end
    return false
end

-- Safe root move list and static score for the inaccuracy fallback. The score
-- is measured from the side-to-move perspective, like Engine.Analyze().
function Engine.GetLegalMoves(fen)
    local ok, position = pcall(parseFEN, fen)
    if not ok or type(position) ~= "table" then
        return nil, tostring(position)
    end
    local result = {}
    for _, move in ipairs(legalMoves(position, false)) do
        result[#result + 1] = uci(move)
    end
    return result
end

function Engine.EvaluatePosition(fen)
    local ok, position = pcall(parseFEN, fen)
    if not ok or type(position) ~= "table" then
        return nil, tostring(position)
    end
    return evaluate(position) / 100
end

-- Reuse the search engine's canonical dead-position test (including same-colour
-- bishop-only endings) so the draw assistant cannot disagree with Local search.
function Engine.IsInsufficientMaterial(fen)
    local ok, position = pcall(parseFEN, fen)
    if not ok or type(position) ~= "table" then return false end
    return insufficientMaterial(position)
end

-- Five bounded specialist evaluators. These are transparent heuristic evaluators,
-- not five extra full-strength search engines. They provide independent signals
-- to help the Stockfish and local alpha-beta searches spot positional/tactical risk.
function Engine.EvaluateSpecialists(fen)
    local s = parseFEN(fen)
    local material, pawnStructure, tactics = 0, 0, 0
    local pawnFiles = {[1]={},[-1]={}}
    local pawns = {[1]={},[-1]={}}

    for i=0,127 do
        if on(i) then
            local p=s.b[i]
            if p~="." then
                local side=color(p)
                local kind=lower(p)
                if kind~="k" then material=material+side*(VALUE[kind] or 0) end
                if kind=="p" then
                    local file=(i%16)+1
                    pawnFiles[side][file]=(pawnFiles[side][file] or 0)+1
                    table.insert(pawns[side],i)
                end

                -- Tactical safety: distinguish attacked/undefended pieces from
                -- defended pieces under pressure. Pinned-piece legality is a later search job.
                if kind~="k" then
                    local attackedByEnemy=attacked(s,i,-side)
                    local defendedByFriend=attacked(s,i,side)
                    if attackedByEnemy then
                        local value=math.min(VALUE[kind] or 0,600)
                        local risk=defendedByFriend and 0.055 or 0.19
                        tactics=tactics-side*value*risk
                    end
                end
            end
        end
    end

    -- Pawn-structure specialist: doubled/isolated pawns and passed-pawn potential.
    for _,side in ipairs({1,-1}) do
        for file,count in pairs(pawnFiles[side]) do
            if count>1 then pawnStructure=pawnStructure-side*(count-1)*14 end
        end
        for _,sq in ipairs(pawns[side]) do
            local file=(sq%16)+1
            local row=math.floor(sq/16)
            local hasNeighbor=(pawnFiles[side][file-1] or 0)>0
                or (pawnFiles[side][file+1] or 0)>0
            if not hasNeighbor then pawnStructure=pawnStructure-side*11 end

            local blockedByEnemy=false
            for _,enemySq in ipairs(pawns[-side]) do
                local enemyFile=(enemySq%16)+1
                local enemyRow=math.floor(enemySq/16)
                local sameOrAdjacent=math.abs(enemyFile-file)<=1
                local enemyAhead=(side==1 and enemyRow<row) or (side==-1 and enemyRow>row)
                if sameOrAdjacent and enemyAhead then
                    blockedByEnemy=true
                    break
                end
            end
            if not blockedByEnemy then
                local advance=side==1 and (6-row) or (row-1)
                pawnStructure=pawnStructure+side*(18+math.max(0,advance)*7)
            end
        end
    end

    -- King-safety specialist: check status, attacked king-ring squares and pawn shield.
    local function kingSafetyFor(side)
        local king=kingSquare(s,side)
        if not king then return -500 end
        local score=0
        if inCheck(s,side) then score=score-130 end
        local ringPressure=0
        for _,d in ipairs(KING) do
            local target=king+d
            if on(target) and attacked(s,target,-side) then ringPressure=ringPressure+1 end
        end
        score=score-ringPressure*19
        local shieldRank=king+(side==1 and -16 or 16)
        local pawn=side==1 and "P" or "p"
        for fileOffset=-1,1 do
            local shieldSquare=shieldRank+fileOffset
            if on(shieldSquare) and s.b[shieldSquare]==pawn then score=score+12 end
        end
        return score
    end
    local kingSafety=kingSafetyFor(1)-kingSafetyFor(-1)

    -- Mobility/endgame specialist: legal move counts from both sides, with EP
    -- permission retained only for the actual side to move.
    local whiteState=cloneState(s)
    whiteState.side=1
    if s.side~=1 then whiteState.ep=-1 end
    local blackState=cloneState(s)
    blackState.side=-1
    if s.side~=-1 then blackState.ep=-1 end
    local whiteMobility=#legalMoves(whiteState)
    local blackMobility=#legalMoves(blackState)
    local mobility=math.clamp((whiteMobility-blackMobility)*3,-180,180)

    if inCheck(s,-1) then tactics=tactics+65 end
    if inCheck(s,1) then tactics=tactics-65 end

    local composite=material+kingSafety*0.9+pawnStructure+mobility*0.8+tactics
    return {
        Material=math.floor(material+0.5),
        KingSafety=math.floor(kingSafety+0.5),
        PawnStructure=math.floor(pawnStructure+0.5),
        Mobility=math.floor(mobility+0.5),
        Tactics=math.floor(tactics+0.5),
        Composite=math.floor(composite+0.5),
        Perspective="White",
    }
end

function Engine.UCIToSquares(move)
    if type(move)~="string" or #move<4 then return nil end
    local from,to=sqIndex(string.sub(move,1,2)),sqIndex(string.sub(move,3,4))
    if not from or not to then return nil end
    return {From=string.sub(move,1,2),To=string.sub(move,3,4),Promotion=string.sub(move,5,5)~="" and string.sub(move,5,5) or nil}
end

-- External NNUE provider registration. The bundled distilled prototype remains the
-- fallback unless explicitly disabled; changing evaluator identity clears persistent TT.
function Engine.RegisterNNUEProvider(provider, blend, version)
    local valid = type(provider) == "function"
        or (type(provider) == "table" and type(provider.Evaluate) == "function")
    if not valid then return false, "provider must be a function or {Evaluate=function}" end
    NNUEBridge.Provider = provider
    clearPersistentTT()
    NNUEBridge.Blend = math.clamp(tonumber(blend) or 0.22, 0, 1)
    NNUEBridge.Version = tostring(version or (type(provider) == "table" and provider.Version) or "custom provider")
    NNUEBridge.Cache = {}
    NNUEBridge.CacheOrder = {}
    NNUEBridge.LastError = nil
    return true, "external NNUE provider registered; expects white-centric centipawns"
end

function Engine.DisableNNUEProvider()
    NNUEBridge.Provider = nil
    clearPersistentTT()
    NNUEBridge.Cache = {}
    NNUEBridge.CacheOrder = {}
    NNUEBridge.Version = NNUEModel.Version
    return true, "external provider disabled; bundled distilled NNUE remains available"
end

-- LuaEng+ and Local use this exact evaluator blend inside RoBot's alpha-beta
-- search. The default is deliberately conservative because this compact NNUE
-- prototype was distilled against the older classical evaluator, not independently
-- strength-trained. Changing the blend clears persistent TT scores.
function Engine.SetNNUEBlend(blend)
    local value = tonumber(blend)
    if not value or value ~= value or value == math.huge or value == -math.huge then
        return false, "NNUE blend must be a finite number"
    end
    value = math.clamp(value, 0, 0.35)
    if math.abs(value - NNUEBridge.Blend) >= 0.0001 then
        NNUEBridge.Blend = value
        clearPersistentTT()
    end
    return true, NNUEBridge.Blend
end

function Engine.SetBundledNNUEEnabled(enabled)
    NNUEBridge.BundledEnabled = enabled == true
    clearPersistentTT()
    return NNUEBridge.BundledEnabled
end

function Engine.GetNNUEStatus()
    local modelInfo=NNUEModel.GetInfo()
    local providerPresent=NNUEBridge.Provider~=nil
    local bundledEnabled=NNUEBridge.BundledEnabled==true
    local bundledUsable=bundledEnabled and modelInfo.WeightsValid==true
    local enabled=providerPresent or bundledUsable
    return {
        Enabled=enabled,
        Mode=providerPresent and "external provider"
            or (bundledUsable and "bundled distilled prototype"
            or (bundledEnabled and "bundled prototype invalid · classical fallback" or "classical fallback")),
        Version=providerPresent and NNUEBridge.Version or NNUEModel.Version,
        ExternalProviderPresent=providerPresent,
        BundledEnabled=bundledEnabled,
        ClassicalFallbackAvailable=true,
        ModelValid=modelInfo.WeightsValid==true,
        Blend=NNUEBridge.Blend,
        Evaluations=NNUEBridge.Evaluations,
        Failures=NNUEBridge.Failures,
        LastError=NNUEBridge.LastError,
        CacheEntries=#NNUEBridge.CacheOrder,
        IncrementalUpdatesImplemented=true,
        ProviderIncrementalHooksAvailable=type(NNUEBridge.Provider) == "table"
            and type(NNUEBridge.Provider.CreateAccumulator) == "function"
            and type(NNUEBridge.Provider.UpdateAccumulator) == "function"
            and type(NNUEBridge.Provider.EvaluateAccumulator) == "function" or false,
        Model=modelInfo,
    }
end

function Engine.GetNNUEModelInfo()
    return NNUEModel.GetInfo()
end

function Engine.ValidateNNUEModel()
    local info=NNUEModel.GetInfo()
    return info.WeightsValid==true,info
end

function Engine.RunNNUEConsistencyTest(fen, plies, seed)
    local startFen=fen or "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    local modelOK=NNUEModel.Validate()
    if not modelOK then return {Passed=false,Error="bundled NNUE weight dimensions are invalid"} end
    local ok,state=pcall(parseFEN,startFen)
    if not ok then return {Passed=false,Error=tostring(state)} end
    plies=math.max(1,math.min(math.floor(tonumber(plies) or 48),256))
    local randomState=math.floor(tonumber(seed) or 20261229)%4294967296
    if randomState<=0 then randomState=137 end
    local function rand(n)
        randomState=(randomState*1664525+1013904223)%4294967296
        return (randomState%n)+1
    end
    local checked,failures=0,0
    local maxDelta=0
    for ply=0,plies do
        local incremental=state.nnueAcc or NNUEModel.BuildAccumulator(state)
        local rebuilt=NNUEModel.BuildAccumulator(state)
        checked=checked+1
        for h=1,NNUEModel.HiddenSize do
            local delta=math.abs((incremental[h] or 0)-(rebuilt[h] or 0))
            if delta>maxDelta then maxDelta=delta end
            if delta~=0 then failures=failures+1 end
        end
        local incrementalScore=NNUEModel.Evaluate(state)
        local saved=state.nnueAcc
        state.nnueAcc=rebuilt
        local rebuiltScore=NNUEModel.Evaluate(state)
        state.nnueAcc=saved
        if math.abs(incrementalScore-rebuiltScore)>0.000001 then failures=failures+1 end
        if ply<plies then
            local moves=legalMoves(state,false)
            if #moves==0 or state.half>=100 or insufficientMaterial(state) then break end
            state=apply(state,moves[rand(#moves)])
        end
    end
    return {Passed=failures==0,PositionsChecked=checked,Failures=failures,
        MaxAccumulatorDelta=maxDelta,Model=NNUEModel.Version,
        Note="incremental sparse feature accumulator compared with full rebuild after every legal random ply"}
end

-- Multi-position NNUE stress test. This checks only accumulator correctness;
-- it does not measure playing strength or validate the model's training targets.
function Engine.RunNNUEStressTest(options)
    options=type(options)=="table" and options or {}
    local plies=math.clamp(math.floor(tonumber(options.Plies) or 72),16,256)
    local seed=math.floor(tonumber(options.Seed) or 20261229)
    local openings={
        {Name="initial",FEN="rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"},
        {Name="middlegame-castling",FEN="r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1"},
        {Name="rook-pawn-ending",FEN="8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1"},
        {Name="promotion-pressure",FEN="r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1"},
    }
    local report={Passed=true,PliesPerPosition=plies,Positions={},TotalPositionsChecked=0,
        TotalFailures=0,Seed=seed,Scope="multi-position incremental-vs-full NNUE accumulator consistency only"}
    for index,item in ipairs(openings) do
        local ok,result=pcall(Engine.RunNNUEConsistencyTest,item.FEN,plies,seed+(index-1)*7919)
        local passed=ok and type(result)=="table" and result.Passed==true
        report.Positions[#report.Positions+1]={Name=item.Name,Passed=passed,
            PositionsChecked=ok and tonumber(result.PositionsChecked) or 0,
            Failures=ok and tonumber(result.Failures) or 1,
            Error=not ok and tostring(result) or (ok and result.Error or nil)}
        report.TotalPositionsChecked=report.TotalPositionsChecked+(ok and tonumber(result.PositionsChecked) or 0)
        report.TotalFailures=report.TotalFailures+(ok and tonumber(result.Failures) or 1)
        if not passed then report.Passed=false end
    end
    return report
end

function Engine.RunNNUESpecialTransitionTests()
    local cases={
        {Name="white-en-passant",FEN="rnbqkbnr/ppp1pppp/8/3pP3/8/8/PPPP1PPP/RNBQKBNR w KQkq d6 0 3",Move="e5d6"},
        {Name="black-en-passant",FEN="rnbqkbnr/pppp1ppp/8/8/3pP3/8/PPP2PPP/RNBQKBNR b KQkq e3 0 2",Move="d4e3"},
        {Name="white-kingside-castling",FEN="r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1",Move="e1g1"},
        {Name="black-kingside-castling",FEN="r3k2r/8/8/8/8/8/8/R3K2R b KQkq - 0 1",Move="e8g8"},
        {Name="black-queenside-castling",FEN="r3k2r/8/8/8/8/8/8/R3K2R b KQkq - 0 1",Move="e8c8"},
        {Name="promotion-queen",FEN="4k3/P7/8/8/8/8/8/4K3 w - - 0 1",Move="a7a8q"},
        {Name="promotion-knight",FEN="4k3/P7/8/8/8/8/8/4K3 w - - 0 1",Move="a7a8n"},
        {Name="promotion-capture",FEN="1r2k3/P7/8/8/8/8/8/4K3 w - - 0 1",Move="a7b8q"},
        {Name="black-promotion-capture",FEN="4k3/8/8/8/8/8/6p1/K6R b - - 0 1",Move="g2h1q"},
    }
    local results={}
    local passed=true
    for _,item in ipairs(cases) do
        local ok,state=pcall(parseFEN,item.FEN)
        local move=nil
        if ok then
            for _,candidate in ipairs(legalMoves(state,false)) do
                if uci(candidate)==item.Move then move=candidate; break end
            end
        end
        local child=move and apply(state,move) or nil
        local rebuilt=child and NNUEModel.BuildAccumulator(child) or nil
        local accumulatorOK=child~=nil and type(child.nnueAcc)=="table"
        if accumulatorOK then
            for h=1,NNUEModel.HiddenSize do
                if child.nnueAcc[h]~=rebuilt[h] then accumulatorOK=false; break end
            end
        end
        local itemOK=ok and move~=nil and accumulatorOK
        results[#results+1]={Name=item.Name,Passed=itemOK,Move=item.Move}
        if not itemOK then passed=false end
    end
    return {Passed=passed,Tests=results,Count=#results,
        Note="nine forced special-move transitions compared incremental NNUE accumulators with full rebuilds"}
end

local function sanForState(state, move)
    local moving = state.b[move.from]
    local kind = lower(moving)
    local capture = state.b[move.to] ~= "." or move.ep
    local text = ""
    if move.castle then
        text = move.to > move.from and "O-O" or "O-O-O"
    else
        if kind ~= "p" then
            text = string.upper(kind)
            local alternatives = {}
            for _, other in ipairs(legalMoves(state, false)) do
                if other.from ~= move.from and other.to == move.to
                    and state.b[other.from] == moving then
                    alternatives[#alternatives+1] = other
                end
            end
            if #alternatives > 0 then
                local sameFile, sameRank = false, false
                for _, other in ipairs(alternatives) do
                    if other.from % 16 == move.from % 16 then sameFile=true end
                    if math.floor(other.from/16) == math.floor(move.from/16) then sameRank=true end
                end
                if not sameFile then text=text..string.sub(sqName(move.from),1,1)
                elseif not sameRank then text=text..string.sub(sqName(move.from),2,2)
                else text=text..sqName(move.from) end
            end
        elseif capture then
            text = string.sub(sqName(move.from),1,1)
        end
        if capture then text=text.."x" end
        text=text..sqName(move.to)
        if move.promo then text=text.."="..string.upper(move.promo) end
    end
    local child=apply(state,move)
    if inCheck(child, child.side) then
        text=text..(#legalMoves(child,false)==0 and "#" or "+")
    end
    return text
end

-- Candidate-by-candidate analysis. Scores are returned from the root side's
-- perspective; candidate count and per-child budget are capped for mobile clients.
function Engine.AnalyzeCandidates(fen, options)
    options=options or {}
    local root=parseFEN(fen)
    local moves=legalMoves(root,false)
    local limit=math.max(1,math.min(tonumber(options.MaxCandidates) or 8,#moves))
    local depth=math.max(1,math.min(tonumber(options.Depth) or 3,5))
    local nodeLimit=math.max(1000,math.min(tonumber(options.NodeLimit) or 8000,40000))
    local timeLimit=math.max(50,math.min(tonumber(options.TimeLimitMs) or 300,1500))
    local ordered={}
    for _,move in ipairs(moves) do
        local child=apply(root,move)
        local static=-evaluate(child)
        ordered[#ordered+1]={Move=uci(move),Internal=move,Static=static}
    end
    table.sort(ordered,function(a,b) return a.Static>b.Static end)
    local results={}
    for i=1,math.min(limit,#ordered) do
        local item=ordered[i]
        local childFen=serializeFEN(apply(root,item.Internal))
        local ok,analysis=pcall(Engine.Analyze,childFen,{
            Depth=depth,NodeLimit=nodeLimit,TimeLimitMs=timeLimit,
        })
        local score=ok and type(analysis)=="table" and tonumber(analysis.Score) or nil
        local rootScore=score and -score or item.Static
        results[#results+1]={
            Move=item.Move, ScoreCp=rootScore,
            Depth=ok and tonumber(analysis.Depth) or 0,
            Nodes=ok and tonumber(analysis.Nodes) or 0,
            PV=ok and analysis.PV or {},
            Error=not ok and tostring(analysis) or nil,
        }
    end
    table.sort(results,function(a,b) return a.ScoreCp>b.ScoreCp end)
    local best=results[1] and results[1].ScoreCp or nil
    for _,item in ipairs(results) do
        item.LossCp=best and math.max(0,best-item.ScoreCp) or 0
        if item.LossCp>=300 then item.Grade="blunder"
        elseif item.LossCp>=150 then item.Grade="mistake"
        elseif item.LossCp>=70 then item.Grade="inaccuracy"
        else item.Grade="candidate" end
    end
    return {Candidates=results, BestScoreCp=best, Analyzed=#results, LegalMoves=#moves,
        Depth=depth, Perspective=root.side==1 and "White" or "Black"}
end

function Engine.TacticalAudit(fen, options)
    local report=Engine.AnalyzeCandidates(fen,options or {})
    local first,second=report.Candidates[1],report.Candidates[2]
    local specialists=Engine.EvaluateSpecialists(fen)
    report.BestMove=first and first.Move or nil
    report.SecondMove=second and second.Move or nil
    report.BestGapCp=first and second and (first.ScoreCp-second.ScoreCp) or nil
    report.Specialists=specialists
    report.Caution = first and first.LossCp>100 and "candidate search is incomplete; inspect deeper"
        or "candidate audit is bounded and not a proof of tactical correctness"
    return report
end

-- A reproducible benchmark over fixed positions. Each result contains its own
-- limits and NPS, so runs can be compared only when limits are held constant.
function Engine.Benchmark(options)
    options=options or {}
    local depth=math.max(1,math.min(tonumber(options.Depth) or 3,6))
    local nodeLimit=math.max(1000,math.min(tonumber(options.NodeLimit) or 12000,100000))
    local timeLimit=math.max(50,math.min(tonumber(options.TimeLimitMs) or 500,3000))
    local positions={
        {Name="Opening",FEN="rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"},
        {Name="Open middlegame",FEN="r2q1rk1/pp2bppp/2n1pn2/2pp4/3P4/2P1PN2/PP1NBPPP/R1BQ1RK1 w - - 0 9"},
        {Name="Pawn ending",FEN="8/8/8/2k5/3p4/3P4/4K3/8 w - - 0 1"},
    }
    local report={Depth=depth,NodeLimit=nodeLimit,TimeLimitMs=timeLimit,Positions={},TotalNodes=0,TotalTimeMs=0,
        TotalQNodes=0,TotalTTHits=0,TotalBetaCutoffs=0,TotalNullCutoffs=0,Passed=true,
        VerificationScope="best-move legality and search telemetry only; not a playing-strength proof",
        StrengthVerified=false}
    for _,position in ipairs(positions) do
        local started=os.clock()
        local ok,result=pcall(Engine.Analyze,position.FEN,{Depth=depth,NodeLimit=nodeLimit,TimeLimitMs=timeLimit})
        local elapsed=(os.clock()-started)*1000
        local valid=ok and type(result)=="table" and result.BestMove
            and Engine.IsLegalMove(position.FEN,result.BestMove)
        local metric=ok and type(result.Metrics)=="table" and result.Metrics or {}
        local row={Name=position.Name,Passed=valid==true,LegalMoveValidated=valid==true,
            BestMove=ok and result.BestMove or nil,Depth=ok and result.Depth or 0,Nodes=ok and result.Nodes or 0,
            TimeMs=elapsed,NPS=elapsed>0 and math.floor((tonumber(result and result.Nodes) or 0)/(elapsed/1000)) or 0,
            QNodes=tonumber(metric.QNodes) or 0,TTHits=tonumber(metric.TTHits) or 0,
            BetaCutoffs=tonumber(metric.BetaCutoffs) or 0,NullCutoffs=tonumber(metric.NullCutoffs) or 0,
            LMRResearches=tonumber(metric.LMRResearches) or 0,PVSResearches=tonumber(metric.PVSResearches) or 0,
            Stopped=ok and result.Stopped==true or false,
            Error=not ok and tostring(result) or nil}
        report.Positions[#report.Positions+1]=row
        report.TotalNodes=report.TotalNodes+row.Nodes
        report.TotalTimeMs=report.TotalTimeMs+elapsed
        report.TotalQNodes=report.TotalQNodes+row.QNodes
        report.TotalTTHits=report.TotalTTHits+row.TTHits
        report.TotalBetaCutoffs=report.TotalBetaCutoffs+row.BetaCutoffs
        report.TotalNullCutoffs=report.TotalNullCutoffs+row.NullCutoffs
        if not row.Passed then report.Passed=false end
    end
    report.AverageNPS=report.TotalTimeMs>0 and math.floor(report.TotalNodes/(report.TotalTimeMs/1000)) or 0
    return report
end

-- Generates bounded self-play records for a later offline trainer. It does NOT
-- train or replace network weights on the live client. Records include positions,
-- engine move, score and final outcome; keep small batches on mobile devices.
function Engine.RunSelfPlay(options)
    options=options or {}
    local maxPlies=math.max(4,math.min(tonumber(options.MaxPlies) or 32,120))
    local depth=math.max(1,math.min(tonumber(options.Depth) or 2,4))
    local nodeLimit=math.max(1000,math.min(tonumber(options.NodeLimit) or 2500,12000))
    local timeLimit=math.max(50,math.min(tonumber(options.TimeLimitMs) or 120,800))
    local startFen=options.FEN or "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    local state=parseFEN(startFen)
    local startSide, startFullmove = state.side, state.full
    local moves,sans,samples={}, {}, {}
    local repetitions={[repetitionKey(state)]=1}
    local result="*"
    local termination="ply limit"
    for ply=1,maxPlies do
        local currentMoves=legalMoves(state,false)
        if #currentMoves==0 then
            if inCheck(state,state.side) then result=state.side==1 and "0-1" or "1-0"; termination="checkmate"
            else result="1/2-1/2"; termination="stalemate" end
            break
        end
        local currentRepeat=repetitions[repetitionKey(state)] or 0
        if state.half>=100 or currentRepeat>=3 or insufficientMaterial(state) then
            result="1/2-1/2"
            termination=state.half>=100 and "50-move threshold"
                or (currentRepeat>=3 and "threefold repetition" or "insufficient material")
            break
        end
        local fen=serializeFEN(state)
        local analysis=Engine.Analyze(fen,{Depth=depth,NodeLimit=nodeLimit,TimeLimitMs=timeLimit})
        if not analysis.BestMove or not Engine.IsLegalMove(fen,analysis.BestMove) then
            result="*"; termination="engine returned no verified legal move"; break
        end
        local selected
        for _,candidate in ipairs(legalMoves(state,false)) do
            if uci(candidate)==analysis.BestMove then selected=candidate; break end
        end
        if not selected then result="*"; termination="move could not be matched to legal list"; break end
        samples[#samples+1]={FEN=fen,Move=analysis.BestMove,Side=state.side==1 and "white" or "black",
            ScoreWhiteCp=(tonumber(analysis.Score) or 0)*state.side,Depth=analysis.Depth,Nodes=analysis.Nodes}
        sans[#sans+1]=sanForState(state,selected)
        moves[#moves+1]=analysis.BestMove
        state=apply(state,selected,true)
        local key=repetitionKey(state)
        repetitions[key]=(repetitions[key] or 0)+1
        local remaining=legalMoves(state,false)
        if #remaining==0 then
            if inCheck(state,state.side) then result=state.side==1 and "0-1" or "1-0"; termination="checkmate"
            else result="1/2-1/2"; termination="stalemate" end
            break
        elseif state.half>=100 or repetitions[key]>=3 or insufficientMaterial(state) then
            result="1/2-1/2"
            termination=state.half>=100 and "50-move threshold" or (repetitions[key]>=3 and "threefold repetition" or "insufficient material")
            break
        end
    end
    for _,sample in ipairs(samples) do sample.Result=result end
    return {Result=result,Termination=termination,Plies=#moves,UCI=moves,SAN=sans,
        StartFEN=startFen,StartSide=startSide==1 and "white" or "black",StartFullmove=startFullmove,
        Samples=samples,FinalFEN=serializeFEN(state),Depth=depth,NodeLimit=nodeLimit,TimeLimitMs=timeLimit}
end

function Engine.ExportPGN(game, tags)
    if type(game)~="table" or type(game.SAN)~="table" then return nil,"game has no SAN move list" end
    tags=type(tags)=="table" and tags or {}
    local defaultFen="rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    local startFen=type(game.StartFEN)=="string" and game.StartFEN or defaultFen
    local fields={}
    for token in startFen:gmatch("%S+") do fields[#fields+1]=token end
    local startSide=(fields[2]=="b" or game.StartSide=="black") and "black" or "white"
    local moveNumber=tonumber(game.StartFullmove) or tonumber(fields[6]) or 1
    moveNumber=math.max(1,math.floor(moveNumber))
    local headers={Event=tags.Event or "Move Assist Self-Play",Site=tags.Site or "Local",
        Date=tags.Date or "????.??.??",Round=tags.Round or "-",White=tags.White or "Move Assist-A",
        Black=tags.Black or "Move Assist-B",Result=game.Result or "*"}
    local out={}
    local function quote(value)
        return tostring(value):gsub("\\", "\\\\"):gsub('"','\\"'):gsub("[\r\n]"," ")
    end
    local headerOrder={"Event","Site","Date","Round","White","Black","Result"}
    if startFen~=defaultFen then
        headers.SetUp="1"
        headers.FEN=startFen
        headerOrder[#headerOrder+1]="SetUp"
        headerOrder[#headerOrder+1]="FEN"
    end
    for _,name in ipairs(headerOrder) do
        out[#out+1]=string.format('[%s "%s"]',name,quote(headers[name]))
    end
    out[#out+1]=""
    local tokens={}
    local sideToMove=startSide
    for index,san in ipairs(game.SAN) do
        if sideToMove=="white" then
            tokens[#tokens+1]=tostring(moveNumber).."."
            tokens[#tokens+1]=tostring(san)
            sideToMove="black"
        else
            if index==1 then tokens[#tokens+1]=tostring(moveNumber).."..." end
            tokens[#tokens+1]=tostring(san)
            sideToMove="white"
            moveNumber=moveNumber+1
        end
    end
    tokens[#tokens+1]=headers.Result
    out[#out+1]=table.concat(tokens," ")
    return table.concat(out,"\n")
end

-- Local paired-color tournament. Default A is RoBot PVS; default B is an independent
-- alpha-beta search/evaluator. They share only the verified move-rules core.
-- Persistent TT reuse is disabled to prevent cross-engine score contamination.
function Engine.RunTournament(options)
    options=options or {}
    local requestedGames=math.max(2,math.min(math.floor(tonumber(options.Games) or 4),20))
    local gameCount=requestedGames-(requestedGames%2)
    local maxPlies=math.max(20,math.min(math.floor(tonumber(options.MaxPlies) or 100),160))
    local totalTimeLimitMs=math.max(1000,math.min(tonumber(options.TotalTimeLimitMs) or 30000,120000))
    local startedAt=os.clock()
    local elo0=tonumber(options.Elo0) or 0
    local elo1=tonumber(options.Elo1) or 5
    local drawRate=tonumber(options.DrawRate) or 0.55
    local profileA=options.A or {Depth=2,NodeLimit=3000,TimeLimitMs=120}
    local profileB=options.B or {Depth=3,NodeLimit=5000,TimeLimitMs=180}
    local defaultFen="rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    local openings={}
    if type(options.Openings)=="table" and #options.Openings>0 then
        for index,opening in ipairs(options.Openings) do
            local fen=type(opening)=="table" and opening.FEN or opening
            local ok=pcall(parseFEN,fen)
            if ok then openings[#openings+1]=fen
            else return nil,"invalid opening FEN at index "..tostring(index) end
        end
    else
        local fen=options.FEN or defaultFen
        local ok,err=pcall(parseFEN,fen)
        if not ok then return nil,"invalid tournament FEN: "..tostring(err) end
        openings[1]=fen
    end
    local stats={Wins=0,Draws=0,Losses=0,Unfinished=0,Games={},RequestedGames=requestedGames,
        PlannedGames=gameCount,PairedColors=true,OpeningCount=#openings,
        RoundedDownToEven=requestedGames~=gameCount,
        EngineIdentity="pending provider selection",
        TTIsolation="persistent transposition table disabled for every tournament move",
        TotalTimeLimitMs=totalTimeLimitMs,VerifiedMoves=0}
    local function boundedProfile(profile)
        profile=type(profile)=="table" and profile or {}
        return {Depth=math.max(1,math.min(math.floor(tonumber(profile.Depth) or 2),8)),
            NodeLimit=math.max(1000,math.min(math.floor(tonumber(profile.NodeLimit) or 3000),120000)),
            TimeLimitMs=math.max(25,math.min(tonumber(profile.TimeLimitMs) or 120,2500))}
    end
    local safeA,safeB=boundedProfile(profileA),boundedProfile(profileB)
    local engineA,engineB=options.EngineA,options.EngineB
    if engineB==nil and options.UseIndependentBaseline~=false then
        engineB={Name="RoBot Independent AlphaBeta",Analyze=function(fen,profile)
            return Engine.AnalyzeIndependent(fen,profile)
        end}
    end
    local function providerName(spec, fallback)
        if type(spec)=="table" then return tostring(spec.Name or spec.Version or fallback) end
        if type(spec)=="function" then return fallback.." (function provider)" end
        return fallback
    end
    local nameA=providerName(engineA,"RoBot PVS local engine")
    local nameB=providerName(engineB,"RoBot B profile")
    local distinctProviders=(engineA~=engineB) and (engineA~=nil or engineB~=nil)
    stats.ProfileA=safeA
    stats.ProfileB=safeB
    stats.EngineAName=nameA
    stats.EngineBName=nameB
    stats.DistinctEngineProviders=distinctProviders
    stats.EngineIdentity=distinctProviders and (nameA.." vs "..nameB)
        or "RoBot local engine; A/B are search profiles, not independent implementations"
    stats.IndependentImplementation=type(engineB)=="table" and engineB.Name=="RoBot Independent AlphaBeta"
    stats.SharedRulesCore=true
    stats.ComparisonType=stats.IndependentImplementation
        and "independent search + evaluation; shared verified legal-move rules core"
        or "provider/profile comparison; inspect EngineA/EngineB identities"
    stats.TTIsolation="RoBot persistent TT disabled; independent baseline uses a fresh per-search TT; external caches remain provider-owned"
    local function requestEngine(spec,fen,profile)
        local ok,result
        if spec==nil then
            local localOptions={Depth=profile.Depth,NodeLimit=profile.NodeLimit,
                TimeLimitMs=profile.TimeLimitMs,UsePersistentTT=false}
            ok,result=pcall(Engine.Analyze,fen,localOptions)
        elseif type(spec)=="function" then
            ok,result=pcall(spec,fen,profile)
        elseif type(spec)=="table" and type(spec.Analyze)=="function" then
            ok,result=pcall(spec.Analyze,fen,profile)
        else
            return nil,"engine provider must be a function or a table with Analyze(fen, options)"
        end
        if not ok then return nil,"provider error: "..tostring(result) end
        if type(result)~="table" then return nil,"provider returned a non-table result" end
        local move=string.lower(tostring(result.BestMove or result.Move or ""))
        if move=="" or not Engine.IsLegalMove(fen,move) then
            return nil,"provider returned no locally verified legal move"
        end
        result.BestMove=move
        return result
    end
    for gameIndex=1,gameCount do
        if (os.clock()-startedAt)*1000>=totalTimeLimitMs then
            stats.TimeBudgetExhausted=true
            break
        end
        local aWhite=(gameIndex%2)==1
        local pairIndex=math.floor((gameIndex+1)/2)
        local gameStartFen=openings[((pairIndex-1)%#openings)+1]
        local state=parseFEN(gameStartFen)
        local repetition={[repetitionKey(state)]=1}
        local sans,moves={},{}
        local result="*"
        local termination="ply limit"
        for _=1,maxPlies do
            if (os.clock()-startedAt)*1000>=totalTimeLimitMs then
                termination="tournament time budget"
                stats.TimeBudgetExhausted=true
                break
            end
            local currentMoves=legalMoves(state,false)
            if #currentMoves==0 then
                if inCheck(state,state.side) then result=state.side==1 and "0-1" or "1-0"; termination="checkmate"
                else result="1/2-1/2"; termination="stalemate" end
                break
            end
            local currentRepeat=repetition[repetitionKey(state)] or 0
            if state.half>=100 or currentRepeat>=3 or insufficientMaterial(state) then
                result="1/2-1/2"
                termination=state.half>=100 and "50-move threshold"
                    or (currentRepeat>=3 and "threefold repetition" or "insufficient material")
                break
            end
            local sideIsWhite=state.side==1
            local sideIsA=(sideIsWhite==aWhite)
            local profile=sideIsA and safeA or safeB
            local provider=sideIsA and engineA or engineB
            local fen=serializeFEN(state)
            local analysis,providerError=requestEngine(provider,fen,profile)
            if not analysis or not analysis.BestMove or not Engine.IsLegalMove(fen,analysis.BestMove) then
                termination="engine failed legal-move verification: "..tostring(providerError or "invalid result")
                result="*"
                break
            end
            local selected
            for _,candidate in ipairs(legalMoves(state,false)) do
                if uci(candidate)==analysis.BestMove then selected=candidate; break end
            end
            if not selected then termination="legal move lookup failed"; break end
            sans[#sans+1]=sanForState(state,selected)
            moves[#moves+1]=analysis.BestMove
            stats.VerifiedMoves=stats.VerifiedMoves+1
            state=apply(state,selected,true)
            local key=repetitionKey(state)
            repetition[key]=(repetition[key] or 0)+1
            local replies=legalMoves(state,false)
            if #replies==0 then
                if inCheck(state,state.side) then result=state.side==1 and "0-1" or "1-0"; termination="checkmate"
                else result="1/2-1/2"; termination="stalemate" end
                break
            elseif state.half>=100 or repetition[key]>=3 or insufficientMaterial(state) then
                result="1/2-1/2"
                termination=state.half>=100 and "50-move threshold"
                    or (repetition[key]>=3 and "threefold repetition" or "insufficient material")
                break
            end
        end
        local aResult="unfinished"
        if result=="1/2-1/2" then stats.Draws=stats.Draws+1; aResult="draw"
        elseif result=="1-0" or result=="0-1" then
            local whiteWon=result=="1-0"
            local aWon=(whiteWon==aWhite)
            if aWon then stats.Wins=stats.Wins+1; aResult="win"
            else stats.Losses=stats.Losses+1; aResult="loss" end
        else
            stats.Unfinished=stats.Unfinished+1
        end
        stats.Games[#stats.Games+1]={Index=gameIndex,Pair=pairIndex,OpeningIndex=((pairIndex-1)%#openings)+1,
            StartFEN=gameStartFen,StartSide=(gameStartFen:match("^%S+%s+(%S+)")=="b") and "black" or "white",
            AColor=aWhite and "White" or "Black",Result=result,AResult=aResult,Termination=termination,
            Plies=#moves,UCI=moves,SAN=sans}
        local completed=stats.Wins+stats.Draws+stats.Losses
        if completed>=math.min(4,gameCount) then
            local interim=Engine.ComputeSPRT(stats.Wins,stats.Draws,stats.Losses,elo0,elo1,drawRate)
            if interim and interim.Decision~="continue" then
                stats.StoppedEarly=true
                stats.StopDecision=interim.Decision
                break
            end
        end
        if stats.TimeBudgetExhausted then break end
    end
    stats.GamesPlayed=#stats.Games
    stats.CompletedResults=stats.Wins+stats.Draws+stats.Losses
    stats.CompletedGames=stats.CompletedResults
    stats.UnfinishedGames=stats.Unfinished
    stats.SPRT,stats.SPRTError=Engine.ComputeSPRT(stats.Wins,stats.Draws,stats.Losses,elo0,elo1,drawRate)
    stats.ModelWarning="Fixed-draw-rate trinomial W/D/L likelihood; incomplete games excluded. Default A/B use different search and evaluation implementations but share the locally verified legal-move rules core."
    stats.ElapsedMs=(os.clock()-startedAt)*1000
    return stats
end

-- Trinomial WDL SPRT approximation with a fixed draw-rate assumption.
-- Useful for local screening, but not a replacement for Fishtest/fastchess.
function Engine.ComputeSPRT(wins, draws, losses, elo0, elo1, drawRate, alpha, beta)
    wins=tonumber(wins); draws=tonumber(draws); losses=tonumber(losses)
    elo0=tonumber(elo0) or 0; elo1=tonumber(elo1) or 5
    drawRate=tonumber(drawRate) or 0.55
    alpha=tonumber(alpha) or 0.05; beta=tonumber(beta) or 0.05
    local function finite(value)
        return type(value)=="number" and value==value and value<math.huge and value> -math.huge
    end
    if not finite(wins) then return nil,"invalid numeric input: wins" end
    if not finite(draws) then return nil,"invalid numeric input: draws" end
    if not finite(losses) then return nil,"invalid numeric input: losses" end
    if not finite(elo0) then return nil,"invalid numeric input: elo0" end
    if not finite(elo1) then return nil,"invalid numeric input: elo1" end
    if not finite(drawRate) then return nil,"invalid numeric input: drawRate" end
    if not finite(alpha) then return nil,"invalid numeric input: alpha" end
    if not finite(beta) then return nil,"invalid numeric input: beta" end
    for name,value in pairs({wins=wins,draws=draws,losses=losses}) do
        if value<0 or value%1~=0 then return nil,"W/D/L counts must be non-negative integers: "..name end
    end
    if elo1<=elo0 then return nil,"Elo1 must be greater than Elo0" end
    if drawRate<0 or drawRate>=1 then return nil,"drawRate must be in [0,1)" end
    if alpha<=0 or alpha>=0.5 or beta<=0 or beta>=0.5 then
        return nil,"alpha and beta must be strictly between 0 and 0.5"
    end
    local function expectedScore(elo) return 1/(1+10^(-elo/400)) end
    local function probabilities(elo)
        -- The logistic Elo curve gives expected score, not the decisive-game
        -- win probability. With a fixed draw rate D, solve E=P(win)+D/2.
        -- Reject incompatible assumptions instead of silently clamping to a
        -- degenerate distribution that assigns zero probability to outcomes.
        local expected=expectedScore(elo)
        local decisiveWin=(expected-drawRate*0.5)/(1-drawRate)
        if decisiveWin<=0 or decisiveWin>=1 then return nil end
        return {(1-drawRate)*decisiveWin,drawRate,(1-drawRate)*(1-decisiveWin)}
    end
    local p0,p1=probabilities(elo0),probabilities(elo1)
    if not p0 or not p1 then
        return nil,"fixed draw rate is incompatible with one or both Elo hypotheses"
    end
    local llr=0
    local outcomes={{wins,p1[1],p0[1]},{draws,p1[2],p0[2]},{losses,p1[3],p0[3]}}
    for _,entry in ipairs(outcomes) do
        if entry[1]>0 then
            if entry[2]<=0 or entry[3]<=0 then return nil,"invalid SPRT likelihood" end
            llr=llr+entry[1]*math.log(entry[2]/entry[3])
        end
    end
    local upper=math.log((1-beta)/alpha)
    local lower=math.log(beta/(1-alpha))
    local total=wins+draws+losses
    local score=total>0 and (wins+draws*0.5)/total or nil
    local estimatedElo=score and (score<=0 and -400 or score>=1 and 400 or -400*math.log10(1/score-1)) or nil
    return {W=wins,D=draws,L=losses,Games=total,LLR=llr,Upper=upper,Lower=lower,
        Decision=llr>=upper and "accept H1" or (llr<=lower and "accept H0" or "continue"),
        Score=score,ApproxElo=estimatedElo,Elo0=elo0,Elo1=elo1,DrawRate=drawRate,
        Model="trinomial WDL likelihood with fixed draw-rate assumption"}
end

-- Deterministic random-play property tests. These do not prove the move
-- generator correct by themselves; they stress state transitions, FEN/hash
-- round trips, and the legal-move API across reproducible random positions.
function Engine.FuzzTest(options)
    options=type(options)=="table" and options or {}
    local games=math.clamp(math.floor(tonumber(options.Games) or 3),1,8)
    local maxPlies=math.clamp(math.floor(tonumber(options.MaxPlies) or 32),1,100)
    local requestedSeed=tonumber(options.Seed) or 20261229
    if requestedSeed~=requestedSeed or requestedSeed==math.huge or requestedSeed== -math.huge then
        requestedSeed=20261229
    end
    local seed=math.floor(requestedSeed)
    seed=((seed%2147483646)+2147483646)%2147483646+1
    local initialSeed=seed
    local starts=options.Openings
    if type(starts)~="table" or #starts==0 then
        starts={
            "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
            "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1",
            "8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1",
            "r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1",
        }
    end
    local validStarts={}
    for index,fen in ipairs(starts) do
        if index>8 then break end
        local ok=pcall(parseFEN,fen)
        if not ok then
            return {Passed=false,Seed=initialSeed,Error="invalid fuzz opening at index "..tostring(index),
                Games=0,Positions=0,Moves=0,Failures={{Index=index,FEN=tostring(fen)}}}
        end
        validStarts[#validStarts+1]=fen
    end
    local function nextRandom(limit)
        seed=(seed*48271)%2147483647
        return (seed%limit)+1
    end
    local report={Passed=true,Seed=initialSeed,FinalSeed=nil,Games=0,Positions=0,Moves=0,
        HashChecks=0,FENRoundTrips=0,LegalMoveChecks=0,TerminalPositions=0,Failures={}}
    local function fail(kind,game,ply,fen,detail)
        report.Passed=false
        report.Failures[#report.Failures+1]={Kind=kind,Game=game,Ply=ply,
            FEN=string.sub(tostring(fen),1,180),Detail=string.sub(tostring(detail),1,180)}
    end
    for game=1,games do
        local starting=validStarts[((game-1)%#validStarts)+1]
        local ok,state=pcall(parseFEN,starting)
        if not ok then
            fail("parse",game,0,starting,state)
            break
        end
        for ply=0,maxPlies do
            local fen=serializeFEN(state)
            report.Positions=report.Positions+1
            local h1,h2=computeZobrist(state)
            report.HashChecks=report.HashChecks+1
            if h1~=state.hash1 or h2~=state.hash2 then
                fail("incremental-hash",game,ply,fen,"incremental hash differs from recomputed hash")
                break
            end
            local roundOK,roundState=pcall(parseFEN,fen)
            report.FENRoundTrips=report.FENRoundTrips+1
            local keyMismatch=roundOK and fenKey(roundState)~=fenKey(state)
            local hash1Mismatch=roundOK and roundState.hash1~=state.hash1
            local hash2Mismatch=roundOK and roundState.hash2~=state.hash2
            if not roundOK or keyMismatch or hash1Mismatch or hash2Mismatch then
                local detail=roundOK and ("key="..tostring(keyMismatch).." hash1="..tostring(hash1Mismatch)
                    .." hash2="..tostring(hash2Mismatch).." k1="..fenKey(state).." k2="..fenKey(roundState).." round="..serializeFEN(roundState)) or tostring(roundState)
                fail("fen-roundtrip",game,ply,fen,detail)
                break
            end
            local moves=legalMoves(state,false)
            if #moves==0 then
                report.TerminalPositions=report.TerminalPositions+1
                break
            end
            if ply==maxPlies then break end
            local chosen=moves[nextRandom(#moves)]
            local moveText=uci(chosen)
            if not Engine.IsLegalMove(fen,moveText) then
                fail("legal-move-api",game,ply,fen,"generated move rejected by public legality validator: "..moveText)
                break
            end
            report.LegalMoveChecks=report.LegalMoveChecks+1
            local child=apply(state,chosen)
            if child.side~=-state.side or child.ply~=state.ply+1 then
                fail("state-transition",game,ply,fen,"side-to-move or ply transition mismatch")
                break
            end
            state=child
            report.Moves=report.Moves+1
        end
        report.Games=report.Games+1
        if #report.Failures>0 then break end
    end
    report.FinalSeed=seed
    report.FailuresCount=#report.Failures
    report.SeedReproducible=true
    report.Scope="deterministic random legal-play state-transition checks; not a playing-strength test"
    return report
end

-- Independently exercises the plain alpha-beta implementation on varied boards.
-- It verifies API stability and move legality, not relative playing strength.
function Engine.RunIndependentSearchSuite(options)
    options=type(options)=="table" and options or {}
    local depth=math.clamp(math.floor(tonumber(options.Depth) or 2),1,4)
    local nodeLimit=math.clamp(math.floor(tonumber(options.NodeLimit) or 2500),1000,12000)
    local timeLimit=math.clamp(tonumber(options.TimeLimitMs) or 180,50,800)
    local positions={
        {Name="opening",FEN="rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"},
        {Name="castling-middlegame",FEN="r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1"},
        {Name="rook-pawn-ending",FEN="8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1"},
        {Name="promotion-pressure",FEN="r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1"},
    }
    local report={Passed=true,Depth=depth,NodeLimit=nodeLimit,TimeLimitMs=timeLimit,
        Positions={},StrengthVerified=false,
        Scope="independent alpha-beta API and legal-move checks; not a strength comparison"}
    for _,item in ipairs(positions) do
        local started=os.clock()
        local ok,result=pcall(Engine.AnalyzeIndependent,item.FEN,{Depth=depth,
            NodeLimit=nodeLimit,TimeLimitMs=timeLimit})
        local legal=ok and type(result)=="table" and type(result.BestMove)=="string"
            and Engine.IsLegalMove(item.FEN,result.BestMove)
        local row={Name=item.Name,Passed=legal==true,LegalMoveValidated=legal==true,
            BestMove=ok and result.BestMove or nil,CompletedDepth=ok and result.Depth or 0,
            Nodes=ok and result.Nodes or 0,TimeMs=(os.clock()-started)*1000,
            Stopped=ok and result.Stopped==true or false,
            Error=not ok and tostring(result) or (ok and not legal and "no legal move returned" or nil)}
        report.Positions[#report.Positions+1]=row
        if not row.Passed then report.Passed=false end
    end
    return report
end

-- Tactical-position candidate audit: checks that candidate generation remains
-- legal and structurally valid across forcing/complex positions. This is not a
-- solved tactical-suite score and must not be interpreted as one.
function Engine.RunTacticalCandidateSuite(options)
    options=type(options)=="table" and options or {}
    local depth=math.clamp(math.floor(tonumber(options.Depth) or 2),1,3)
    local candidates=math.clamp(math.floor(tonumber(options.MaxCandidates) or 4),2,6)
    local nodeLimit=math.clamp(math.floor(tonumber(options.NodeLimit) or 1500),1000,6000)
    local timeLimit=math.clamp(tonumber(options.TimeLimitMs) or 100,50,500)
    local positions={
        {Name="open-start",FEN="rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"},
        {Name="kiwipete-tactical",FEN="r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1"},
        {Name="middlegame-tension",FEN="r2q1rk1/pp2bppp/2n1pn2/2pp4/3P4/2P1PN2/PP1NBPPP/R1BQ1RK1 w - - 0 9"},
        {Name="promotion-tactics",FEN="r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1"},
        {Name="pawn-ending",FEN="8/8/8/2k5/3p4/3P4/4K3/8 w - - 0 1"},
    }
    local report={Passed=true,Depth=depth,MaxCandidates=candidates,Positions={},
        Scope="candidate legality/shape regression across tactical positions; not move-quality certification"}
    for _,item in ipairs(positions) do
        local ok,result=pcall(Engine.AnalyzeCandidates,item.FEN,{Depth=depth,
            MaxCandidates=candidates,NodeLimit=nodeLimit,TimeLimitMs=timeLimit})
        local legal=ok and type(result)=="table" and type(result.Candidates)=="table"
            and #result.Candidates>0
        if legal then
            for _,candidate in ipairs(result.Candidates) do
                if type(candidate.Move)~="string" or not Engine.IsLegalMove(item.FEN,candidate.Move) then
                    legal=false; break
                end
            end
        end
        local row={Name=item.Name,Passed=legal==true,Analyzed=ok and result.Analyzed or 0,
            LegalMoves=ok and result.LegalMoves or 0,
            Error=not ok and tostring(result) or (ok and not legal and "candidate missing or illegal" or nil)}
        report.Positions[#report.Positions+1]=row
        if not row.Passed then report.Passed=false end
    end
    return report
end

-- Deeper but still practical reference perft: canonical initial-position depth 4.
function Engine.RunDeepPerftTest(options)
    options=type(options)=="table" and options or {}
    local nodeLimit=math.clamp(math.floor(tonumber(options.NodeLimit) or 300000),100000,500000)
    local timeLimitMs=math.clamp(tonumber(options.TimeLimitMs) or 10000,1000,15000)
    local state=parseFEN("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1")
    local budget={Nodes=0,NodeLimit=nodeLimit,TimeLimitMs=timeLimitMs,StartedAt=os.clock(),Stopped=false}
    local nodes=perftBounded(state,4,budget)
    local elapsed=(os.clock()-budget.StartedAt)*1000
    local complete=not budget.Stopped
    return {Passed=complete and nodes==197281,Complete=complete,Depth=4,
        Expected=197281,Actual=nodes,Visited=budget.Nodes,NodeLimit=nodeLimit,
        TimeLimitMs=timeLimitMs,TimeMs=elapsed,
        Note=complete and "canonical initial-position depth-4 reference count" or "incomplete: node/time budget reached"}
end

-- Depth 5 is deliberately an attempt rather than a default gate: the canonical
-- 4,865,609-node count is expensive on mobile clients and must never be faked.
function Engine.RunPerftDepth5Attempt(options)
    options=type(options)=="table" and options or {}
    local nodeLimit=math.clamp(math.floor(tonumber(options.NodeLimit) or 5600000),100000,7000000)
    local timeLimitMs=math.clamp(tonumber(options.TimeLimitMs) or 5000,1000,10000)
    local state=parseFEN("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1")
    local budget={Nodes=0,NodeLimit=nodeLimit,TimeLimitMs=timeLimitMs,StartedAt=os.clock(),Stopped=false}
    local nodes=perftBounded(state,5,budget)
    local elapsed=(os.clock()-budget.StartedAt)*1000
    local complete=not budget.Stopped
    return {Passed=complete and nodes==4865609,Complete=complete,Depth=5,
        Expected=4865609,Actual=nodes,Visited=budget.Nodes,NodeLimit=nodeLimit,
        TimeLimitMs=timeLimitMs,TimeMs=elapsed,
        Note=complete and "canonical initial-position depth-5 reference count" or "incomplete: node/time budget reached; partial count is not a perft result"}
end

function Engine.RunReleaseGate(options)
    options=type(options)=="table" and options or {}
    local depth=math.clamp(math.floor(tonumber(options.PerftDepth) or 3),1,4)
    local fuzzOptions=type(options.Fuzz)=="table" and options.Fuzz or {}
    local benchmarkOptions=type(options.Benchmark)=="table" and options.Benchmark or {}
    local tests={}
    local function record(name,ok,result)
        tests[#tests+1]={Name=name,Passed=ok==true,Result=result}
    end
    local ok,perft=pcall(Engine.RunPerftSuite,depth)
    record("perft-regressions",ok and type(perft)=="table" and perft.Passed==true,
        ok and perft or tostring(perft))
    local fuzzOK,fuzz=pcall(Engine.FuzzTest,{Games=fuzzOptions.Games or 6,
        MaxPlies=fuzzOptions.MaxPlies or 64,Seed=fuzzOptions.Seed or 20261229,
        Openings=fuzzOptions.Openings})
    record("deterministic-state-fuzz",fuzzOK and type(fuzz)=="table" and fuzz.Passed==true,
        fuzzOK and fuzz or tostring(fuzz))
    local benchOK,bench=pcall(Engine.Benchmark,{Depth=benchmarkOptions.Depth or 3,
        NodeLimit=benchmarkOptions.NodeLimit or 8000,
        TimeLimitMs=benchmarkOptions.TimeLimitMs or 400})
    record("search-legality-benchmark",benchOK and type(bench)=="table" and bench.Passed==true,
        benchOK and bench or tostring(bench))
    local nnueOK,nnueReport=pcall(Engine.RunNNUEStressTest,{
        Plies=tonumber(options.NNUEPlies) or 72,Seed=tonumber(options.NNUESeed) or 20261229})
    record("nnue-multi-position-incremental-stress",nnueOK and type(nnueReport)=="table" and nnueReport.Passed==true,
        nnueOK and nnueReport or tostring(nnueReport))
    local specialOK,specialReport=pcall(Engine.RunNNUESpecialTransitionTests)
    record("nnue-special-move-accumulator",specialOK and type(specialReport)=="table" and specialReport.Passed==true,
        specialOK and specialReport or tostring(specialReport))
    local modelOK,modelInfo=pcall(Engine.ValidateNNUEModel)
    record("nnue-model-weight-integrity",modelOK and modelInfo==true,
        modelOK and select(2,Engine.ValidateNNUEModel()) or tostring(modelInfo))
    local independentOptions=type(options.Independent)=="table" and options.Independent or {}
    local independentOK,independent=pcall(Engine.RunIndependentSearchSuite,independentOptions)
    record("independent-alpha-beta-legality",independentOK and type(independent)=="table" and independent.Passed==true,
        independentOK and independent or tostring(independent))
    local tacticalOptions=type(options.Tactical)=="table" and options.Tactical or {}
    local tacticalOK,tactical=pcall(Engine.RunTacticalCandidateSuite,tacticalOptions)
    record("tactical-candidate-legality-suite",tacticalOK and type(tactical)=="table" and tactical.Passed==true,
        tacticalOK and tactical or tostring(tactical))
    if options.DeepPerft==true then
        local deepOptions=type(options.DeepPerftOptions)=="table" and options.DeepPerftOptions or {}
        local deepOK,deep=pcall(Engine.RunDeepPerftTest,deepOptions)
        record("initial-position-perft-depth-4",deepOK and type(deep)=="table" and deep.Passed==true,
            deepOK and deep or tostring(deep))
    end
    if options.PerftDepth5Attempt==true then
        local depth5Options=type(options.PerftDepth5Options)=="table" and options.PerftDepth5Options or {}
        local d5OK,d5=pcall(Engine.RunPerftDepth5Attempt,depth5Options)
        record("initial-position-perft-depth-5-attempt",d5OK and type(d5)=="table" and d5.Passed==true,
            d5OK and d5 or tostring(d5))
    end
    local allPassed=true
    for _,test in ipairs(tests) do if not test.Passed then allPassed=false end end
    local failedCount=0
    for _,test in ipairs(tests) do if not test.Passed then failedCount=failedCount+1 end end
    return {Version=ENGINE_RELEASE_VERSION,Passed=allPassed,Tests=tests,TestCount=#tests,
        FailedCount=failedCount,LocalChecksPassed=allPassed,
        TargetRuntimeVerified=false,StrengthVerified=false,IndependentTournamentVerified=false,
        NNUETrainingIndependentlyValidated=false,
        Scope="local correctness/reliability gate only; no Roblox runtime, independent Elo, or playing-strength certification",
        ReleaseNote="A PASS means only that the listed local checks passed. It is not a 10/10 strength or runtime sign-off."}
end

function Engine.GetDiagnostics()
    return {Version=ENGINE_RELEASE_VERSION,BuildStage="verification candidate",
        PersistentTT=Engine.GetPersistentTTStatus(),SearchHeuristics=Engine.GetSearchHeuristicStatus(),
        NNUE=Engine.GetNNUEStatus(),
        FENValidation=true,LegalMoveVerification=true,PerftDepthMaximum=6,
        DeepPerftDepth4Available=true,Depth5PerftAttemptAvailable=true,PublicPerftIsBudgeted=true,AnalyzeDepthMaximum=18,
        AnalyzeNodeLimitMaximum=6000000,AnalyzeTimeLimitMaximumMs=30000,
        FuzzTestAvailable=true,ReleaseGateAvailable=true,IndependentSearchSuiteAvailable=true,
        TacticalCandidateSuiteAvailable=true,NNUEStressSuiteAvailable=true,
        StrengthVerified=false,TargetRuntimeVerified=false,IndependentTournamentVerified=false,
        NNUETrainingIndependentlyValidated=false,NeuralWeightsBundled=true,
        NNUEModel=Engine.GetNNUEModelInfo(),IndependentEngineAvailable=true,LocalSyzygyBundled=false,
        VerificationScope="local tests only; Roblox runtime and external strength remain unverified"}
end

return Engine

end)()

SecondaryEngine.PublicAPI = {
    Version="20x-release-candidate-6-brilliant-bullet-sacrifice-search-plus",
    Engine=SecondaryEngine,
    GetDiagnostics=SecondaryEngine.GetDiagnostics,
    ReleaseStage="verification candidate",
    FuzzTest=SecondaryEngine.FuzzTest,
    RunIndependentSearchSuite=SecondaryEngine.RunIndependentSearchSuite,
    RunTacticalCandidateSuite=SecondaryEngine.RunTacticalCandidateSuite,
    RunNNUEStressTest=SecondaryEngine.RunNNUEStressTest,
    RunDeepPerftTest=SecondaryEngine.RunDeepPerftTest,
    RunPerftDepth5Attempt=SecondaryEngine.RunPerftDepth5Attempt,
    RunReleaseGate=SecondaryEngine.RunReleaseGate,
    ComputeSPRT=SecondaryEngine.ComputeSPRT,
    RunTournament=SecondaryEngine.RunTournament,
    ClearPersistentTT=SecondaryEngine.ClearPersistentTT,
    GetPersistentTTStatus=SecondaryEngine.GetPersistentTTStatus,
    ClearSearchHeuristics=SecondaryEngine.ClearSearchHeuristics,
    GetSearchHeuristicStatus=SecondaryEngine.GetSearchHeuristicStatus,
    RunSelfPlay=SecondaryEngine.RunSelfPlay,
    Benchmark=SecondaryEngine.Benchmark,
    AnalyzeCandidates=SecondaryEngine.AnalyzeCandidates,
    TacticalAudit=SecondaryEngine.TacticalAudit,
    AnalyzeIndependent=SecondaryEngine.AnalyzeIndependent,
    RunNNUEConsistencyTest=SecondaryEngine.RunNNUEConsistencyTest,
    RunNNUESpecialTransitionTests=SecondaryEngine.RunNNUESpecialTransitionTests,
    GetNNUEModelInfo=SecondaryEngine.GetNNUEModelInfo,
    ValidateNNUEModel=SecondaryEngine.ValidateNNUEModel,
}
if SharedEnv then pcall(function()
    SharedEnv.MOVE_ASSIST_ENGINE_API=SecondaryEngine.PublicAPI
end) end
if ExecutorEnv and ExecutorEnv~=SharedEnv then
    pcall(function()
        ExecutorEnv.MOVE_ASSIST_ENGINE_API=SecondaryEngine.PublicAPI
    end)
end

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local HttpService = game:GetService("HttpService")
local RunService = game:GetService("RunService")
local Stats = game:GetService("Stats")

local function PerformHttpRequest(Options, TimeoutSeconds, IsCancelled)
    TimeoutSeconds = math.clamp(tonumber(TimeoutSeconds) or 8, 1, 20)
    local Handler = nil
    local Candidates = {}
    pcall(function() if type(request) == "function" then table.insert(Candidates, request) end end)
    pcall(function() if type(http_request) == "function" then table.insert(Candidates, http_request) end end)
    pcall(function()
        local Syn = syn
        if type(Syn) == "table" and type(Syn.request) == "function" then
            table.insert(Candidates, Syn.request)
        end
    end)
    if ExecutorEnv then
        for _, Name in ipairs({"request", "http_request"}) do
            local Candidate = rawget(ExecutorEnv, Name)
            if type(Candidate) == "function" then table.insert(Candidates, Candidate) end
        end
    end
    Handler = Candidates[1]

    local Done, Result, Failure = false, nil, nil
    local Worker = task.spawn(function()
        local Ok, Value = pcall(function()
            if Handler then
                return Handler(Options)
            end
            return HttpService:RequestAsync(Options)
        end)
        if Ok then Result = Value else Failure = Value end
        Done = true
    end)

    local Started = os.clock()
    while not Done and (os.clock() - Started) < TimeoutSeconds do
        if type(IsCancelled) == "function" and IsCancelled() then
            pcall(task.cancel, Worker)
            return nil, "request cancelled"
        end
        task.wait(0.03)
    end
    if not Done then
        pcall(task.cancel, Worker)
        return nil, "request timeout"
    end
    if Failure then return nil, tostring(Failure) end
    if type(Result) ~= "table" then
        return nil, "invalid HTTP response shape"
    end

    if type(Result.Body) ~= "string" and type(Result.body) == "string" then
        Result.Body = Result.body
    end
    if Result.StatusCode == nil then Result.StatusCode = Result.StatusCode or Result.statusCode end
    if Result.Status == nil then Result.Status = Result.status end
    if type(Result.Body) ~= "string" then
        return nil, "HTTP response missing body"
    end
    local Status = tonumber(Result.StatusCode or Result.Status or 200)
    local Success = Result.Success
    if Success == false or (Status and (Status < 200 or Status >= 300)) then
        return nil, "HTTP status " .. tostring(Status or "failure") .. ": " .. string.sub(Result.Body, 1, 96)
    end
    return Result
end

local Player = Players.LocalPlayer
local PlayerGui = Player:WaitForChild("PlayerGui")

local ENGINE_DEPTH = 18
local MIN_RANDOM_DEPTH = 7
local API_URL = "https://stockfish.online/api/s/v2.php?fen="
local CLOUD_EVAL_URL = "https://lichess.org/api/cloud-eval?fen="
local CLOUD_MULTI_PV = 5
local CLOUD_REQUEST_GAP = 1.25
local DRAW_LOSS_THRESHOLD = 3.0
local DRAW_NEAR_ZERO = 0.35
local MAX_DRAW_ROUTE_LOSS = 0.80
local MULTIPV_SESSION_CACHE_LIMIT = 96
local MultiPVSessionCache = {}
local MultiPVSessionCacheOrder = {}

local Configuration = {
    ["Use Second Engine"] = false,
    ["Engine Selector Enabled"] = true,
    ["Engine Mode"] = "Auto",
    ["SSB Enabled"] = true,
    ["SSB Max Loss"] = 0.18,
    ["SSB Last Status"] = "waiting for candidate lines",
    ["SSB Last Features"] = nil,
    ["Auto Play Driver"] = "Auto",
    ["Engine Selector Status"] = "waiting for board profile",
    ["Stockfish JSON Status"] = "waiting for first response",
    ["Stockfish Valid Since"] = nil,
    ["Stockfish Engine Version"] = "unknown",
    ["Stockfish Last Error"] = nil,
    ["Stockfish Endpoint Health"] = {},
    ["Stockfish Providers"] = {

        {Name="ChessAPI", URL="https://chess-api.com/v1", Method="POST", Parser="ChessAPI", MaxDepth=18, Timeout=14, ReportedEngine="Stockfish 19 NNUE (provider-declared)"},
        {Name="StockfishOnline", URL=API_URL, Method="GET", Parser="StockfishOnline", MaxDepth=15, Timeout=8, ReportedEngine="Stockfish 17.1 (service-declared)"},
    },
    ["Stockfish Provider Index"] = 1,
    ["Stockfish Provider Attempts"] = 3,
    ["Stockfish Request Count"] = 0,
    ["Stockfish Success Count"] = 0,
    ["Stockfish Failure Count"] = 0,
    ["Stockfish Recovery Count"] = 0,
    ["Stockfish Last Provider"] = "none",
    ["Stockfish Last Latency Ms"] = 0,
    ["Stockfish Average Latency Ms"] = 0,
    ["Stockfish Last Score Perspective"] = "white",
    ["Stockfish Last PV Count"] = 0,
    ["Stockfish Provider Diagnostics"] = {},
    ["Stockfish Variants"] = 3,
    ["Stockfish Max Thinking Ms"] = 100,
    ["RoBot Perft Status"] = "not run · tap diagnostics in developer build",
    ["Use Syzygy Tablebase"] = true,
    ["Syzygy Status"] = "ready · probes only supported <=7-piece positions",
    ["Syzygy Timeout"] = 4,
    ["NNUE Status"] = "bundled distilled NNUE active · external provider optional",
    ["Ecosystem Lab Status"] = "idle · benchmark/self-play tools ready",
    ["RoBot Status"] = "ready · native-engine bridge + alpha-beta",
    ["Native Engine Status"] = "checking for game VortexBot / Chess.Bot",
    ["Mating Pattern Status"] = "waiting for the first board scan",
    ["ShadowMate Status"] = "hidden mate core armed · waiting for a board",
    ["ShadowMate Last FEN"] = nil,
    ["ShadowMate Last Move"] = nil,
    ["ShadowMate Last Mate"] = nil,
    ["ShadowMate Last Scan"] = 0,
    ["ShadowMate Snapshot"] = nil,
    ["Draw Hunter Claim Hint"] = nil,
    ["Assistant Engines Status"] = "five optional assistants ready · not in Autoplay engine selector",
    ["Assistant Engines Results"] = nil,
    ["Assistant Auto Analysis"] = true,
    ["Assistant Last Analysis FEN"] = nil,
    ["Assistant Last Analysis Session"] = nil,
    ["Assistant Scan Busy"] = false,
    ["Assistant Scan Generation"] = 0,
    ["Assistant Next Auto Scan"] = 0,
    ["Use Tactical Scout"] = true,
    ["Use Opponent Reader"] = true,
    ["Use Defense Guard"] = true,
    ["Use Endgame Draw Hunter"] = true,
    ["Use Hint Engine"] = true,
    ["Use Five Specialists"] = true,
    ["Five Specialist Status"] = "waiting for first evaluation",
    ["Five Specialist Scores"] = nil,
    ["Board Sync Status"] = "waiting for live board",
    ["Use MultiPV"] = true,
    ["MultiPV Status"] = "waiting for first position",
    ["MultiPV Last Line Count"] = 0,
    ["MultiPV Last Depth"] = 0,
    ["MultiPV Cache Hits"] = 0,
    ["MultiPV Cache Misses"] = 0,
    ["MultiPV Last Used"] = "none",
    ["Second Engine Status"] = "RoBot local engine ready · automatic fallback",
    ["Second Engine Last Score"] = nil,
    ["Second Engine Last Depth"] = 0,
    ["Council Status"] = "waiting for candidates",
    ["Auto Play"] = false,
    Delay = 0.25,
    ["Slider Min"] = 0,
    ["Slider Max"] = 15,

    ["Use Book"] = true,
    ["Levy Sacrifices"] = true,
    ["Selected Gambit"] = "None",
    ["Gambit Plan"] = "Adaptive",

    ["Inaccuracy Mode"] = true,
    ["Inaccuracy Rate"] = 100,
    ["Humanization Percentage"] = 2,
    ["Showmanship Trigger"] = 34,
    ["Showmanship Mode"] = true,
    ["Showmanship State"] = nil,
    ["Showmanship Status"] = "warming up · waiting for a live game",
    ["Showmanship Last Event"] = "none",
    ["Predictive Premoves"] = true,
    ["Predictive Reply Cache"] = nil,
    ["Prediction Cache Status"] = "waiting for an analyzed continuation",
    ["Prediction Cache Hits"] = 0,
    ["Prediction Cache Misses"] = 0,
    ["Premove Delay"] = 0.001,
    ["Board Poll Interval"] = 0.01,
    ["Engine Board Snapshots"] = {Stockfish=nil, Local=nil, LuaEngPlus=nil, ShadowMate=nil, TacticalScout=nil, OpponentReader=nil, DefenseGuard=nil, DrawHunter=nil, HintEngine=nil},
    ["Assistant Board Snapshots"] = {},
    ["Engine Board Poll Count"] = 0,
    ["LuaEng+ Bullet Mode"] = true,
    ["LuaEng+ Search Depth"] = 15,
    ["LuaEng+ Root Search Ms"] = 90,
    ["LuaEng+ Native Time Ms"] = 400,
    ["LuaEng+ Reply Search Depth"] = 7,
    ["LuaEng+ Reply Search Ms"] = 18,
    ["LuaEng+ NNUE Blend"] = 0.05,
    ["LuaEng+ NNUE Status"] = "RoBot NNUE blend will be initialized on first LuaEng+ search",
    ["Inaccuracy Profile"] = "Random",
    ["Active Inaccuracy Profile"] = "Spicy",
    ["Performance Target"] = "Random",
    ["Active Performance Target"] = "90-94",
    ["Inaccuracy Rate Manual"] = false,
    ["Performance Band Status"] = "waiting for a new game",
    ["Draw Hunt"] = true,
    ["Zugzwang Hunt"] = true,
    ["Repetition Strategy"] = true,
    ["Repetition Status"] = "history not checked",
    ["Zugzwang Status"] = "waiting for an endgame",
    ["Opponent Modeling"] = true,
    ["Opponent Eval Baseline"] = nil,
    ["Opponent Model Stats"] = {
        Samples = 0,
        AverageLoss = 0,
        Quality = 0.5,
        LastLoss = nil,
        LastGrade = "Not rated yet",
        BestLike = 0,
        Good = 0,
        Inaccuracies = 0,
        Mistakes = 0,
        Blunders = 0,
    },
    ["Opponent Forecast"] = "Waiting for an analyzed line.",
    ["Opponent Forecast UCI"] = nil,
    ["Opponent Forecast Confidence"] = "not available",
    ["Grandmaster Mode"] = true,
    ["Play Style"] = "Hikaru",
    ["GM Tactical Audit"] = true,
    ["GM Audit Threshold"] = 0.95,
    ["GM Inaccuracy Audit Margin"] = 0.55,
    ["Current Depth"] = 12,
    ["Next Cloud Request"] = 0,

    ["Force Engine"] = false,

    ["Opponent Style"] = "Unknown",
    ["Opponent Advice"] = "Waiting for moves...",
    ["Next Profile Scan"] = 0,

    Evaluation = nil,
    Continuation = "",

    ["Last FEN"] = nil,
    ["Pending Move"] = nil,
    ["Last Session"] = nil,
    Thinking = false,
    ["Request Token"] = 0,
    ["Next Request"] = 0,
    ["Play Scheduled"] = false,
    ["Schedule Generation"] = 0,
    ["Scheduled Pending"] = nil,
    ["Play In Flight"] = false,
    ["Auto Play Token"] = 0,
    ["Auto Play Status"] = "OFF",
    ["Auto Play Stop Reason"] = nil,

    ["Drag Active"] = false,
    ["Drag Start"] = nil,
    ["Drag Panel Start"] = nil,
    ["Drag Input"] = nil,
    ["Drag Slider"] = false,
    ["Slider Input"] = nil,
}

local function CancelScheduledAutoPlay()
    Configuration["Schedule Generation"] = (tonumber(Configuration["Schedule Generation"]) or 0) + 1
    Configuration["Play Scheduled"] = false
    Configuration["Scheduled Pending"] = nil
end

local NNUEStatusLabel = nil
local NNUEProviderInitNotice = nil
local function FormatNNUEStatus(Status)
    if type(Status)~="table" then
        return "NNUE status unavailable · classical fallback remains available"
    end
    local model=type(Status.Model)=="table" and Status.Model or {}
    local calls=tonumber(Status.Evaluations) or 0
    local failures=tonumber(Status.Failures) or 0
    local modelValid=model.WeightsValid==true
    if Status.ExternalProviderPresent==true then
        local fallback=(Status.BundledEnabled==true and modelValid) and "ready" or "unavailable"
        local text=string.format("External NNUE provider · %s · blend %.0f%% · %d evals · %d failures · bundled fallback %s",
            tostring(Status.Version or "custom"),math.clamp((tonumber(Status.Blend) or 0)*100,0,100),
            calls,failures,fallback)
        if not modelValid then text=text.." · bundled model integrity check failed" end
        if failures>0 and Status.LastError then text=text.." · last error: "..string.sub(tostring(Status.LastError),1,72) end
        return text.." · provider is not Stockfish's native NNUE"
    end
    if Status.BundledEnabled==true and modelValid then
        return string.format("Bundled distilled NNUE prototype · weights valid · %d evals · %d failures · not Stockfish NNUE · training not independently strength-validated",
            calls,failures)
    end
    if Status.BundledEnabled==true and not modelValid then
        return "NNUE weight validation FAILED · classical evaluator fallback active · "
            ..tostring(model.ValidationError or "unknown integrity error")
    end
    return "NNUE disabled · classical evaluator active · "
        ..(modelValid and "bundled distilled prototype is available" or "bundled model integrity check failed")
end

local function RefreshNNUEStatus(Status)
    local failure=nil
    if type(Status)~="table" then
        local ok,result=pcall(SecondaryEngine.GetNNUEStatus)
        if ok and type(result)=="table" then Status=result
        else failure=tostring(result) end
    end
    local display=failure and ("NNUE status error · "..string.sub(failure,1,120))
        or FormatNNUEStatus(Status)
    if NNUEProviderInitNotice then display=NNUEProviderInitNotice.." · "..display end
    Configuration["NNUE Status"]=display
    if NNUEStatusLabel then NNUEStatusLabel.Text=display end
    return Status, failure
end

do
    local injected=(SharedEnv and rawget(SharedEnv,"MOVE_ASSIST_NNUE_EVALUATOR"))
        or (ExecutorEnv and rawget(ExecutorEnv,"MOVE_ASSIST_NNUE_EVALUATOR"))
    local rejectedProviderMessage=nil
    if injected~=nil then
        local ok,message=SecondaryEngine.RegisterNNUEProvider(injected,0.45,"injected NNUE")
        if not ok then rejectedProviderMessage=tostring(message) end
    end
    if rejectedProviderMessage then
        NNUEProviderInitNotice="External NNUE provider rejected · bundled fallback retained · "
            ..rejectedProviderMessage
    end
    RefreshNNUEStatus()
end

local SETTINGS_STORE_KEY = "__MOVE_ASSIST_SETTINGS_V1"
local PERSISTENT_SETTING_KEYS = {
    "Use Book", "Selected Gambit", "Gambit Plan", "Inaccuracy Mode", "Inaccuracy Rate",
    "Humanization Percentage", "Showmanship Trigger", "Showmanship Mode", "Predictive Premoves", "Inaccuracy Profile", "Performance Target", "Inaccuracy Rate Manual", "Draw Hunt",
    "Zugzwang Hunt", "Repetition Strategy", "Opponent Modeling", "Grandmaster Mode",
    "Play Style", "GM Tactical Audit", "Use MultiPV", "Use Five Specialists",
    "Use Tactical Scout", "Use Opponent Reader", "Use Defense Guard",
    "Use Endgame Draw Hunter", "Use Hint Engine",
    "Engine Mode", "SSB Enabled", "SSB Max Loss",
}
local function LoadPersistentSettings()
    local saved = (SharedEnv and rawget(SharedEnv, SETTINGS_STORE_KEY))
        or (ExecutorEnv and rawget(ExecutorEnv, SETTINGS_STORE_KEY))
    if type(saved) ~= "table" then return end
    for _, key in ipairs(PERSISTENT_SETTING_KEYS) do
        local value = saved[key]
        if value ~= nil then
            local default = Configuration[key]
            if type(value) == type(default) then
                if key == "Humanization Percentage" or key == "Showmanship Trigger" then
                    Configuration[key] = math.clamp(math.floor(tonumber(value) or 0),0,100)
                elseif key == "Inaccuracy Rate" then
                    Configuration[key] = math.clamp(math.floor(tonumber(value) or 0),0,500)
                elseif key == "SSB Max Loss" then
                    Configuration[key] = math.clamp(tonumber(value) or 0.18, 0.05, 0.35)
                elseif key == "Performance Target" then
                    local allowed = {
                        Random=true, ["70-78"]=true, ["78-84"]=true,
                        ["84-90"]=true, ["90-94"]=true,
                        ["96-98"]=true, ["98-100"]=true,
                    }

                    Configuration[key] = allowed[value] and value or "Random"
                elseif key == "Inaccuracy Rate Manual" then
                    Configuration[key] = value == true
                elseif key == "Engine Mode" then

                    if value == "Other" then value = "LuaEng+" end
                    local allowed = {Stockfish=true,Local=true,["LuaEng+"]=true,Auto=true}
                    Configuration[key] = allowed[value] and value or "Auto"
                else
                    Configuration[key] = value
                end
            end
        end
    end
end
local function SavePersistentSettings()
    local saved={}
    for _, key in ipairs(PERSISTENT_SETTING_KEYS) do saved[key]=Configuration[key] end
    if SharedEnv then pcall(function()
        SharedEnv[SETTINGS_STORE_KEY]=saved
    end) end
    if ExecutorEnv then pcall(function()
        ExecutorEnv[SETTINGS_STORE_KEY]=saved
    end) end
end
LoadPersistentSettings()

do
local function ReadEnv(Name)
    local Value=(SharedEnv and rawget(SharedEnv,Name))
        or (ExecutorEnv and rawget(ExecutorEnv,Name))
    return Value
end

local function ValidateProvider(Entry, Index)
    local Provider
    if type(Entry) == "string" then
        Provider = {Name="Custom" .. tostring(Index), URL=Entry, Method="GET", Parser="Auto", MaxDepth=15, Timeout=8}
    elseif type(Entry) == "table" then
        Provider = {
            Name=tostring(Entry.Name or ("Custom" .. tostring(Index))),
            URL=tostring(Entry.URL or Entry.Url or ""),
            Method=string.upper(tostring(Entry.Method or "GET")),
            Parser=tostring(Entry.Parser or "Auto"),
            MaxDepth=math.clamp(math.floor(tonumber(Entry.MaxDepth) or 15), 1, 18),
            Timeout=math.clamp(tonumber(Entry.Timeout) or 8, 2, 15),
            ReportedEngine=type(Entry.ReportedEngine)=="string" and Entry.ReportedEngine or nil,
        }
    end
    if not Provider or not Provider.URL:match("^https://") or #Provider.URL > 700 then return nil end
    if Provider.Method ~= "GET" and Provider.Method ~= "POST" then return nil end
    if Provider.Parser ~= "Auto" and Provider.Parser ~= "StockfishOnline" and Provider.Parser ~= "ChessAPI" then return nil end
    Provider.Name = string.sub(Provider.Name, 1, 40)
    return Provider
end

local function LoadStockfishProviderOverrides()
    local defaults = Configuration["Stockfish Providers"]
    local candidates = ReadEnv("MOVE_ASSIST_STOCKFISH_PROVIDERS")
    if type(candidates) ~= "table" then
        local legacy = ReadEnv("MOVE_ASSIST_STOCKFISH_ENDPOINTS")
        if type(legacy) == "table" then candidates = legacy end
    end
    if type(candidates) == "table" then
        local validated, seen = {}, {}
        for i, Entry in ipairs(candidates) do
            if #validated >= 4 then break end
            local Provider = ValidateProvider(Entry, i)
            if Provider and not seen[Provider.URL] then
                seen[Provider.URL] = true
                validated[#validated + 1] = Provider
            end
        end
        if #validated > 0 then
            for _, Provider in ipairs(defaults) do
                if #validated >= 4 then break end
                if not seen[Provider.URL] then
                    seen[Provider.URL] = true
                    validated[#validated + 1] = Provider
                end
            end
            Configuration["Stockfish Providers"] = validated
            Configuration["Stockfish Provider Index"] = 1
        end
    end

    local RequestedVariants = tonumber(ReadEnv("MOVE_ASSIST_STOCKFISH_VARIANTS"))
    if RequestedVariants then Configuration["Stockfish Variants"] = math.clamp(math.floor(RequestedVariants),1,5) end
    local ThinkingBudget = tonumber(ReadEnv("MOVE_ASSIST_STOCKFISH_MAX_THINKING_MS"))
    if ThinkingBudget then Configuration["Stockfish Max Thinking Ms"] = math.clamp(math.floor(ThinkingBudget),10,100) end
    local ProviderAttempts = tonumber(ReadEnv("MOVE_ASSIST_STOCKFISH_PROVIDER_ATTEMPTS"))
    if ProviderAttempts then Configuration["Stockfish Provider Attempts"] = math.clamp(math.floor(ProviderAttempts),1,4) end

end
LoadStockfishProviderOverrides()
end

local Gui = {Parent = true}
function Gui:Destroy()
    self.Parent = nil
end
local Panel = {Visible = true}
local FloatingToggle, Toggle, DelayLabel, BookButton, AnalyzeButton
local GambitButton, ProfileButton, PlayStyleButton
local GambitPlanSelector
local InaccuracyButton, InaccuracyRateButton, InaccuracyProfileButton
local HumanizationButton, DrawHuntButton, PerformanceButton, GrandmasterButton
local ShowmanshipButton, PredictivePremoveButton, PredictionStatusLabel, ShowmanshipStatusLabel
local OpponentModelButton, ZugzwangButton, RepetitionButton, SecondEngineButton
local MultiPVButton, FiveEngineButton, RobotSelfTestButton, NNUERefreshButton, Close
local AssistantTab, AssistantAutoButton, TacticalScoutButton, OpponentReaderButton, DefenseGuardButton, DrawHunterButton, HintEngineButton
local AssistantRunButton, AssistantStatusLabel, AssistantResultsLabel
local SSBButton
local ProfileLabel, EngineLabel, MultiPVLabel, SpecialistLabel, HelpTitle, HelpLabel
local EvalHeading, EvalValueLabel, EvalForecastLabel, EvalWhiteFill

local UpdateFiveSpecialistsDisplay, UpdateMultiPVDisplay, SetMultiPVStatus

do
    local OrionLib = nil
    do
    local OrionSources = {
        "https://raw.githubusercontent.com/Qanuir/orion-ui/refs/heads/main/source.lua",
        "https://raw.githubusercontent.com/Any1Cake/Roblox/main/Libraries/Orion-UI-Library/source.lua",
    }
    local LastLoadError = "no Orion source was attempted"
    for _, SourceUrl in ipairs(OrionSources) do
        local Loaded, LibraryOrError = pcall(function()
            local Source = game:HttpGet(SourceUrl)
            if type(Source) ~= "string" or #Source < 1000 then
                error("Orion source response was empty or unexpectedly short")
            end
            local Compiler = loadstring
            if type(Compiler) ~= "function" then
                error("loadstring is unavailable in this execution environment")
            end
            local Chunk, CompileError = Compiler(Source)
            if not Chunk then error(CompileError or "Orion compile failed") end
            local Library = Chunk()
            if type(Library) ~= "table" or type(Library.MakeWindow) ~= "function"
            or type(Library.Init) ~= "function" then
                error("Downloaded library does not expose the Orion MakeWindow/Init API")
            end
            return Library
        end)
        if Loaded then
            OrionLib = LibraryOrError
            break
        end
        LastLoadError = tostring(LibraryOrError)
    end
    if not OrionLib then
        error("Move Assist RC6 could not load Orion UI: " .. LastLoadError)
    end
end

Configuration.OrionLib = OrionLib

local OrionWindow = OrionLib:MakeWindow({
    Name = "Move Assist Grandmaster Chess Suite",
    HidePremium = true,
    SaveConfig = false,
    IntroEnabled = false,

    CloseCallback = function()
        Configuration["Auto Play"] = false
        Configuration["Auto Play Token"] = (Configuration["Auto Play Token"] or 0) + 1
        Configuration["Pending Move"] = nil
        CancelScheduledAutoPlay()
        Configuration.Thinking = false
        Configuration["Auto Play Status"] = "stopped · Orion hidden"
        Configuration["Auto Play Stop Reason"] = "Orion window hidden"
        Configuration["Engine Selector Status"] = "Orion hidden · Auto Play stopped · press RightShift to reopen"
        if Toggle then
            Toggle:SetState(false)
            Toggle.Text = "AUTO PLAY: OFF · ORION HIDDEN"
        end
    end,
})

local function LocateOrionScreenGui()
    local Roots = {}
    if type(gethui) == "function" then
        local Ok, Root = pcall(gethui)
        if Ok and Root then Roots[#Roots + 1] = Root end
    end
    local CoreOk, CoreGui = pcall(function() return game:GetService("CoreGui") end)
    if CoreOk and CoreGui then Roots[#Roots + 1] = CoreGui end
    for _, Root in ipairs(Roots) do
        local Ok, Children = pcall(function() return Root:GetChildren() end)
        if Ok and type(Children) == "table" then
            for _, Child in ipairs(Children) do
                if Child.Name == "Orion" and Child:IsA("ScreenGui") then
                    return Child
                end
            end
        end
    end
    return nil
end
Configuration.OrionGui = LocateOrionScreenGui()

local MainTab = OrionWindow:MakeTab({Name = "Autoplay", PremiumOnly = false})
local StyleTab = OrionWindow:MakeTab({Name = "Player Styles", PremiumOnly = false})
local EngineTab = OrionWindow:MakeTab({Name = "Engines + SSB", PremiumOnly = false})
local DiagnosticsTab = OrionWindow:MakeTab({Name = "Diagnostics", PremiumOnly = false})
local StatusTab = OrionWindow:MakeTab({Name = "Status + Guide", PremiumOnly = false})
local AssistantTab = OrionWindow:MakeTab({Name = "Assistant Engines", PremiumOnly = false})

local function NewSignal()
    local Signal = {_callbacks = {}}
    function Signal:Connect(Callback)
        local Entry = {Callback = Callback, Connected = true}
        table.insert(self._callbacks, Entry)
        return {
            Disconnect = function()
                Entry.Connected = false
            end,
        }
    end
    function Signal:Fire(...)
        for _, Entry in ipairs(self._callbacks) do
            if Entry.Connected then
                local Ok, CallbackError = pcall(Entry.Callback, ...)
                if not Ok then
                    warn("[MOVE ASSIST RC6] Orion control callback failed: " .. tostring(CallbackError))
                end
            end
        end
    end
    return Signal
end

local ProxyMetatable = {}
ProxyMetatable.__index = function(Object, Key)
    if Key == "Text" then return rawget(Object, "_text") end
    if Key == "Parent" then
        if rawget(Object, "_alive") ~= false then
            return true
        end
        return nil
    end
    return rawget(Object, Key)
end
ProxyMetatable.__newindex = function(Object, Key, Value)
    if Key == "Text" then
        local Text = tostring(Value or "")
        rawset(Object, "_text", Text)
        local Label = rawget(Object, "_orionLabel")
        if Label then
            pcall(function()

                Label:Set(Text)
            end)
        end
        return
    end
    rawset(Object, Key, Value)
end

local function NewProxy(InitialText, IsParagraph, TitleText)
    return setmetatable({
        _text = tostring(InitialText or ""),
        _paragraph = IsParagraph == true,
        _title = TitleText or "Status",
        _alive = true,
        Activated = NewSignal(),
        Focused = NewSignal(),
        FocusLost = NewSignal(),
    }, ProxyMetatable)
end

local function AddStatusLabel(Tab, InitialText, TitleText)
    local Proxy = NewProxy(InitialText, false, TitleText)
    local Label = Tab:AddLabel(tostring(InitialText or ""))
    Proxy._orionLabel = Label
    return Proxy
end

local function AddStatusParagraph(Tab, InitialText, TitleText)
    local Proxy = NewProxy(InitialText, true, TitleText)
    local Label = Tab:AddParagraph(TitleText or "Status", tostring(InitialText or ""))
    Proxy._orionLabel = Label
    return Proxy
end

local function AddAction(Tab, DisplayName, InitialText)
    local Proxy = NewProxy(InitialText or "", false)
    Tab:AddButton({
        Name = DisplayName,
        Callback = function()
            if Gui.Parent then
                Proxy.Activated:Fire()
            end
        end,
    })
    local Label = Tab:AddLabel(tostring(InitialText or ""))
    Proxy._orionLabel = Label
    return Proxy
end

local function AddStateToggle(Tab, DisplayName, DefaultValue, InitialText)
    local Proxy = NewProxy(InitialText or "OFF", false)
    local SuppressCallback = true
    local Control = Tab:AddToggle({
        Name = DisplayName,
        Default = DefaultValue == true,
        Callback = function(Value)
            local Normalized = Value == true
            rawset(Proxy, "_toggleValue", Normalized)
            if not SuppressCallback and Gui.Parent then
                Proxy.Activated:Fire(Normalized)
            end
        end,
    })
    Proxy._orionToggle = Control
    Proxy._orionLabel = Tab:AddLabel(tostring(InitialText or "OFF"))
    Proxy.SetState = function(_, Value)
        local Normalized = Value == true
        rawset(Proxy, "_toggleValue", Normalized)
        if Control and Control.Value ~= Normalized then
            SuppressCallback = true
            local Ok, Failure = pcall(function() Control:Set(Normalized) end)
            SuppressCallback = false
            if not Ok then
                warn("[MOVE ASSIST RC6] Could not synchronize Orion toggle '" .. tostring(DisplayName) .. "': " .. tostring(Failure))
            end
        end
    end
    SuppressCallback = false
    return Proxy
end

FloatingToggle = AddStatusLabel(StatusTab, "♟ MOVE ASSIST · waiting for game · FPS -- · ping --", "Runtime")
Toggle = AddStateToggle(MainTab, "Auto Play", Configuration["Auto Play"] == true, "AUTO PLAY: OFF")
DelayLabel = AddStatusLabel(MainTab, string.format("Move delay: %.2fs", tonumber(Configuration.Delay) or 0.25))
MainTab:AddSlider({
    Name = "Move delay",
    Min = tonumber(Configuration["Slider Min"]) or 0,
    Max = tonumber(Configuration["Slider Max"]) or 15,
    Default = tonumber(Configuration.Delay) or 0.25,
    Increment = 0.05,
    ValueName = "seconds",
    Callback = function(Value)
        if Configuration.Set_Delay then
            Configuration.Set_Delay(Value)
        else
            Configuration.Delay = math.clamp(tonumber(Value) or 0.25, 0, 15)
        end
    end,
})
BookButton = AddStateToggle(MainTab, "Opening book", Configuration["Use Book"] == true, "BOOK: ON")
AnalyzeButton = AddAction(MainTab, "Analyze current position", "Manual analysis")
GambitButton = AddAction(MainTab, "Cycle gambit repertoire", "GAMBIT: NONE")
GambitPlanSelector = MainTab:AddDropdown({
    Name = "Gambit plan",
    Default = Configuration["Gambit Plan"] or "Adaptive",
    Options = {"Adaptive", "Sharp"},
    Callback = function(Value)
        if Configuration.SetGambitPlan then
            Configuration.SetGambitPlan(Value)
        elseif Value == "Adaptive" or Value == "Sharp" then
            Configuration["Gambit Plan"] = Value
        end
    end,
})
DrawHuntButton = AddStateToggle(MainTab, "Draw hunt", Configuration["Draw Hunt"] == true, "DRAW HUNT: ON")
Close = AddAction(MainTab, "STOP AUTO PLAY", "Emergency stop for autoplay")

ProfileButton = AddAction(StyleTab, "Scan opponent", "SCAN OPPONENT")
PlayStyleButton = AddAction(StyleTab, "Cycle player style", "STYLE: HIKARU")
local StyleOptions = {
    "Hikaru", "Magnus", "Mikhail Tal", "Garry Kasparov", "Anatoly Karpov",
    "Fabiano Caruana", "Alireza Firouzja", "Ding Liren", "Viswanathan Anand",
    "José Raúl Capablanca", "Bobby Fischer", "Judit Polgar", "Wesley So",
    "Paul Morphy", "Tigran Petrosian", "AlphaZero-inspired", "Balanced",
    "Levy", "Hans Niemann", "Grandmaster Council", "1350 Elo", "1205 Elo", "700 Elo", "1 Elo",
}
StyleTab:AddDropdown({
    Name = "Player-style profile",
    Default = Configuration["Play Style"] or "Hikaru",
    Options = StyleOptions,
    Callback = function(Value)
        local SelectStyle = Configuration.SelectPlayerStyle
        if type(SelectStyle) == "function" then
            local Ok, Failure = pcall(SelectStyle, Value)
            if not Ok then
                warn("[MOVE ASSIST RC6] Player-style callback failed: " .. tostring(Failure))
                Configuration["Play Style"] = PlayStyles and PlayStyles[Value] and Value or (Configuration["Play Style"] or "Hikaru")
            end
        elseif type(PlayStyles) == "table" and PlayStyles[Value] then
            Configuration["Play Style"] = Value
        end
    end,
})
InaccuracyButton = AddStateToggle(StyleTab, "Inaccuracy mode", Configuration["Inaccuracy Mode"] == true, "INACC: ON")
InaccuracyRateButton = AddAction(StyleTab, "Inaccuracy attempt rate · Cycle", "RATE: 35%")
InaccuracyProfileButton = AddAction(StyleTab, "Inaccuracy loss profile · Cycle", "LOSS: RANDOM")
HumanizationButton = NewProxy(tostring(Configuration["Showmanship Trigger"] or 34), false)
StyleTab:AddTextbox({
    Name = "Contextual showmanship trigger (0–100%)",
    Default = tostring(Configuration["Showmanship Trigger"] or 34),
    TextDisappear = false,
    Callback = function(Value)
        HumanizationButton.Text = tostring(Value or "")
        HumanizationButton.FocusLost:Fire()
    end,
})
HumanizationButton._orionLabel = StyleTab:AddLabel("SHOWMANSHIP TRIGGER: " .. tostring(Configuration["Showmanship Trigger"] or 34) .. "%")
ShowmanshipButton = AddStateToggle(StyleTab, "Contextual showmanship", Configuration["Showmanship Mode"] == true, "SHOWMANSHIP: ON")
PerformanceButton = AddAction(StyleTab, "Play-quality band · Cycle", "BAND: RANDOM")
GrandmasterButton = AddStateToggle(StyleTab, "Grandmaster calculation", Configuration["Grandmaster Mode"] == true, "GM THINK: ON")
OpponentModelButton = AddStateToggle(StyleTab, "Opponent model", Configuration["Opponent Modeling"] == true, "OPP MODEL: ON")
ZugzwangButton = AddStateToggle(StyleTab, "Zugzwang hunt", Configuration["Zugzwang Hunt"] == true, "ZUGZWANG: ON")
RepetitionButton = AddStateToggle(StyleTab, "Repetition strategy", Configuration["Repetition Strategy"] == true, "REPEATS: SMART")

SecondEngineButton = AddAction(EngineTab, "Explain automatic engine policy", "ENGINE PICKER: AUTO")
local EngineModes = {"Stockfish", "Local", "LuaEng+", "Auto"}
EngineTab:AddDropdown({
    Name = "Engine mode (LuaEng+ = bullet native engine)",
    Default = Configuration["Engine Mode"] or "Auto",
    Options = EngineModes,
    Callback = function(Value)
        if Configuration.SetEngineMode then
            Configuration.SetEngineMode(Value)
        else
            Configuration["Engine Mode"] = Value
        end
    end,
})
SSBButton = AddStateToggle(EngineTab, "Stockfish Strategic Brain (SSB)",
    Configuration["SSB Enabled"] ~= false, "SSB: ON · strategic ranking + deeper verification")
Configuration["LuaEng+ Depth Status Proxy"] = AddStatusParagraph(
    EngineTab,
    "LuaEng+ preferred depth 15 · maximum depth 20 · RoBot NNUE · adaptive bullet budget",
    "LuaEng+ depth / NNUE status"
)
EngineTab:AddSlider({
    Name = "LuaEng+ preferred search depth (continues up to 20)",
    Min = 10, Max = 20,
    Default = tonumber(Configuration["LuaEng+ Search Depth"]) or 15,
    Increment = 1,
    ValueName = "depth",
    Callback = function(Value)
        Configuration["LuaEng+ Search Depth"] = math.clamp(math.floor(tonumber(Value) or 15), 10, 20)
    end,
})
EngineTab:AddSlider({
    Name = "LuaEng+ bullet root search budget (hard capped)",
    Min = 35, Max = 130,
    Default = tonumber(Configuration["LuaEng+ Root Search Ms"]) or 90,
    Increment = 5,
    ValueName = "ms",
    Callback = function(Value)
        Configuration["LuaEng+ Root Search Ms"] = math.clamp(tonumber(Value) or 90, 45, 145)
    end,
})
EngineTab:AddSlider({
    Name = "LuaEng+ native engine time budget",
    Min = 100, Max = 1000,
    Default = tonumber(Configuration["LuaEng+ Native Time Ms"]) or 400,
    Increment = 25,
    ValueName = "ms",
    Callback = function(Value)
        Configuration["LuaEng+ Native Time Ms"] = math.clamp(tonumber(Value) or 400, 100, 1000)
    end,
})
EngineTab:AddSlider({
    Name = "LuaEng+ NNUE blend · RoBot evaluator",
    Min = 0, Max = 0.35,
    Default = tonumber(Configuration["LuaEng+ NNUE Blend"]) or 0.05,
    Increment = 0.01,
    ValueName = "blend",
    Callback = function(Value)
        local Blend = math.clamp(tonumber(Value) or 0.05, 0, 0.35)
        Configuration["LuaEng+ NNUE Blend"] = Blend
        if type(SecondaryEngine.SetNNUEBlend) == "function" then
            local Ok, Actual = SecondaryEngine.SetNNUEBlend(Blend)
            if Ok then
                Configuration["LuaEng+ NNUE Status"] = "RoBot NNUE blend active · " .. string.format("%.2f", Actual)
                RefreshNNUEStatus(SecondaryEngine.GetNNUEStatus())
            end
        end
    end,
})
EngineTab:AddSlider({
    Name = "LuaEng+ bullet reply-ponder budget",
    Min = 8, Max = 22,
    Default = tonumber(Configuration["LuaEng+ Reply Search Ms"]) or 18,
    Increment = 1,
    ValueName = "ms / branch",
    Callback = function(Value)
        Configuration["LuaEng+ Reply Search Ms"] = math.clamp(tonumber(Value) or 18, 8, 22)
    end,
})
EngineTab:AddSlider({
    Name = "SSB maximum candidate loss",
    Min = 0.05,
    Max = 0.35,
    Default = tonumber(Configuration["SSB Max Loss"]) or 0.18,
    Increment = 0.01,
    ValueName = "pawns",
    Callback = function(Value)
        if Configuration.SetSSBMaxLoss then
            Configuration.SetSSBMaxLoss(Value)
        else
            Configuration["SSB Max Loss"] = math.clamp(tonumber(Value) or 0.18, 0.05, 0.35)
        end
    end,
})
MultiPVButton = AddStateToggle(EngineTab, "MultiPV candidate cache", Configuration["Use MultiPV"] == true, "MULTIPV CACHE: ON")
PredictivePremoveButton = AddStateToggle(EngineTab, "Predictive premoves", Configuration["Predictive Premoves"] == true, "PREDICTIVE PREMOVES: ON")
FiveEngineButton = AddStateToggle(EngineTab, "Five specialist evaluators", Configuration["Use Five Specialists"] == true, "5 SPECIALISTS: ON")
Configuration.SyzygyButton = AddStateToggle(EngineTab, "Syzygy tablebase", Configuration["Use Syzygy Tablebase"] == true, "SYZYGY TABLEBASE: ON")

RobotSelfTestButton = AddAction(DiagnosticsTab, "RoBot legal-move self-test", "ROBOT SELF-TEST: RUN")
MatingPatternButton = AddAction(DiagnosticsTab, "Scholar's Mate and defense diagnostics", "MATING TEST: RUN")
NNUERefreshButton = AddAction(DiagnosticsTab, "Validate NNUE weights / refresh status", "NNUE STATUS: REFRESH")
Configuration.EcosystemLabButton = AddAction(DiagnosticsTab, "Run RC6 release gate", "RELEASE GATE")

AssistantAutoButton = AddStateToggle(AssistantTab, "Auto-analyze each new position", Configuration["Assistant Auto Analysis"] == true, "AUTO ANALYSIS: ON")
TacticalScoutButton = AddStateToggle(AssistantTab, "Tactical Scout · checks / captures / promotions", Configuration["Use Tactical Scout"] == true, "TACTICAL SCOUT: ON")
OpponentReaderButton = AddStateToggle(AssistantTab, "Opponent Reader · scan every legal reply", Configuration["Use Opponent Reader"] == true, "OPPONENT READER: ON")
DefenseGuardButton = AddStateToggle(AssistantTab, "Defense Guard · avoid immediate mate", Configuration["Use Defense Guard"] == true, "DEFENSE GUARD: ON")
DrawHunterButton = AddStateToggle(AssistantTab, "Endgame Draw Hunter · repetition / stalemate", Configuration["Use Endgame Draw Hunter"] == true, "DRAW HUNTER: ON")
HintEngineButton = AddStateToggle(AssistantTab, "Hint Engine · explain candidate moves", Configuration["Use Hint Engine"] == true, "HINT ENGINE: ON")
AssistantRunButton = AddAction(AssistantTab, "Analyze live board · run enabled assistants", "ASSISTANTS: READY")
AssistantStatusLabel = AddStatusParagraph(AssistantTab, "SHADOWMATE CORE: armed · hidden from Autoplay engine selection", "Hidden mate core")
AssistantResultsLabel = AddStatusParagraph(AssistantTab, "Waiting for a live position. Auto-analysis runs when a new position becomes ours to play; manual scan is also available.", "Assistant results")
AssistantTab:AddParagraph("How the extra engines work", "ShadowMate is the always-on hidden tactical coordinator. The five optional assistants are Tactical Scout, Opponent Reader, Defense Guard, Endgame Draw Hunter and Hint Engine. Auto-analysis can scan each fresh position after the opponent moves; manual scanning is also available. They read the verified live FEN, enumerate legal moves and provide advice. They are not selectable autoplay engines and do not replace Stockfish, Local or LuaEng+. Threefold and 50-move opportunities are claim hints, not automatic draws; Autoplay only chooses a move when the resulting position is an automatic draw.")

ProfileLabel = AddStatusParagraph(StatusTab, "Opponent: Unknown\nLearning profile from live moves...", "Opponent profile")
PredictionStatusLabel = AddStatusParagraph(StatusTab, "Prediction cache: waiting for a validated principal variation", "Predictive premoves")
MatingPatternLabel = AddStatusParagraph(StatusTab, Configuration["Mating Pattern Status"] or "waiting for the first board scan", "Mating patterns")
ShowmanshipStatusLabel = AddStatusParagraph(StatusTab, Configuration["Showmanship Status"] or "warming up", "Contextual showmanship")
EngineLabel = AddStatusParagraph(StatusTab, "Engine idle. Select Stockfish, Local, LuaEng+ or Auto, then start Autoplay.", "Engine status")
NNUEStatusLabel = AddStatusParagraph(StatusTab, tostring(Configuration["NNUE Status"] or "NNUE status pending"), "NNUE evaluator status")
MultiPVLabel = AddStatusParagraph(StatusTab, "MultiPV cache: waiting for analysis", "Candidate lines")
SpecialistLabel = AddStatusParagraph(StatusTab, "Five specialists: waiting for analysis", "Specialist scores")
HelpTitle = AddStatusLabel(StatusTab, "MOVE ASSIST GRANDMASTER SUITE · QUICK GUIDE", "Guide")
HelpLabel = AddStatusParagraph(StatusTab,
    "AUTO PLAY: starts/stops the original RC6 scheduler. It waits for a live online turn and confirms board changes.\n\nENGINE MODES: Stockfish = hosted provider for blitz/rapid; Local = stronger embedded RoBot fallback used when Stockfish JSON fails; LuaEng+ = native game engine requested at depth 20, cross-checked by RoBot iterative-deepening search (preferred depth 15, maximum depth 20) with bundled/injected NNUE blended into the evaluator; actual completed depth depends on the bullet time/node budget; Auto = Stockfish → Local → LuaEng+ fallback. Explicit modes do not silently switch engines. The opening book runs in Auto mode only.\n\nMATING PATTERNS: verifies immediate mate-in-one for any piece, explicitly recognizes Scholar's Mate (Qxf7# supported by Bc4), and checks Black's legal defenses when the pattern is threatened.\n\nSSB: ranks legal candidates using tactical and strategic signals, then requires a deeper engine verification before applying a different move. It does not replace the original RC6 engine core.\n\nPLAYER STYLES: position-aware heuristic preferences inspired by broad player tendencies; they are not trained replicas or exact move imitation.\n\nSHOWMANSHIP: contextual, limited inaccuracies/mistakes and at most one minor-piece blunder in a game. Only eligible in a safe midgame when important pieces are not already under attack; it will not hang the queen/rook, and tactical audit + recovery phases remain active.\n\nPREDICTIVE PREMOVES: in bullet mode, ranks legal opponent replies and searches only the top two priority branches with a strict shared time budget; other time controls can analyze the wider reply set. Only locally legal, verified responses are cached. Terminal, unsafe or unverified branches are deliberately not cached. Cached responses require an exact position-key match and are queued with a 0.001-second requested delay; the 10ms board-poll interval and Roblox scheduling/network latency can be longer.\n\nMULTIPV / FIVE SPECIALISTS: candidate cache and material, king safety, pawn structure, mobility and tactical-risk signals.\n\nSHADOWMATE + ASSISTANT ENGINES: hidden always-on mate tracker supervises all autoplay modes, prioritizes legal immediate mates, protects against one-move mating threats, and preserves a reported forced-mate line. Five optional assistants (Tactical Scout, Opponent Reader, Defense Guard, Endgame Draw Hunter and Hint Engine) read the verified live board and generate hints; none is an Autoplay engine selection. The Draw Hunter separates automatic draws (such as stalemate or insufficient material) from claimable repetition / 50-move opportunities; claimable cases are hints and are not falsely treated as an automatic draw. Otherwise it reports resistance suggestions, not a guaranteed draw.\n\nDIAGNOSTICS: local legal-move tests and release gate report only the checks they actually execute; they are not a live Roblox or playing-strength certificate.", "How it works")
EvalHeading = AddStatusLabel(StatusTab, "RC6 EVALUATION", "Evaluation heading")
EvalValueLabel = AddStatusLabel(StatusTab, "EVAL --", "Evaluation")
EvalForecastLabel = AddStatusLabel(StatusTab, "Forecast: waiting for analysis", "Continuation")
EvalWhiteFill = {Size = nil}

UpdateStockfishEvalPanel = function(Evaluation, Mate, Preview)
    if EvalHeading then EvalHeading.Text = "STOCKFISH · MOVE ASSIST CORE" end
    if EvalValueLabel then
        if Mate~=nil then
            local MateNumber=tonumber(Mate) or 0
            EvalValueLabel.Text=MateNumber>0 and ("MATE +"..tostring(MateNumber))
                or ("MATE "..tostring(MateNumber))
        else
            local Value=tonumber(Evaluation)
            EvalValueLabel.Text=Value==nil and "EVAL --" or string.format("EVAL %+.2f",Value)
        end
    end
    if EvalForecastLabel then
        EvalForecastLabel.Text="3-ply: "..tostring(Preview or "not available")
    end
end

RefreshNNUEStatus()

UpdateFiveSpecialistsDisplay = function(Data)
    if not SpecialistLabel or not SpecialistLabel.Parent then return end
    if not Configuration["Use Five Specialists"] then
        SpecialistLabel.Text = "5 SPECIALISTS: OFF\nLocal search + Stockfish remain active"
        return
    end
    if type(Data) ~= "table" then
        SpecialistLabel.Text = "5 SPECIALISTS: " .. tostring(Configuration["Five Specialist Status"] or "waiting")
        return
    end
    SpecialistLabel.Text = string.format(
        "5 SPECIALISTS · White POV (cp)\nMaterial %+d · King %+d\nPawns %+d · Mobility %+d\nTactics %+d · Combined %+d",
        tonumber(Data.Material) or 0, tonumber(Data.KingSafety) or 0,
        tonumber(Data.PawnStructure) or 0, tonumber(Data.Mobility) or 0,
        tonumber(Data.Tactics) or 0, tonumber(Data.Composite) or 0
    )
end

UpdateMultiPVDisplay = function()
    local Status = tostring(Configuration["MultiPV Status"] or "unknown")
    local Lines = tonumber(Configuration["MultiPV Last Line Count"]) or 0
    local Depth = tonumber(Configuration["MultiPV Last Depth"]) or 0
    local Hits = tonumber(Configuration["MultiPV Cache Hits"]) or 0
    local Used = tostring(Configuration["MultiPV Last Used"] or "none")
    MultiPVLabel.Text = string.format(
        "MULTIPV: %s\nLines: %d · depth: %s · session hits: %d\nLast use: %s",
        Status, Lines, Depth > 0 and tostring(Depth) or "n/a", Hits, Used
    )
end

SetMultiPVStatus = function(Status, LineCount, Depth, Used)
    Configuration["MultiPV Status"] = tostring(Status or "unknown")
    if LineCount ~= nil then
        Configuration["MultiPV Last Line Count"] = tonumber(LineCount) or 0
    end
    if Depth ~= nil then
        Configuration["MultiPV Last Depth"] = tonumber(Depth) or 0
    end
    if Used ~= nil then
        Configuration["MultiPV Last Used"] = tostring(Used)
    end
    if MultiPVLabel and MultiPVLabel.Parent then
        UpdateMultiPVDisplay()
    end
end

end

local Connections = {}
local Closed = false
local CleanupScript = nil

local function Connect(Signal, Callback)
    local Connection = Signal:Connect(Callback)
    table.insert(Connections, Connection)
    return Connection
end

local function UpdateToggle()
    local Enabled = Configuration["Auto Play"] == true
    Toggle:SetState(Enabled)
    local Detail = Enabled and (Configuration["Auto Play Status"] or "enabled")
        or (Configuration["Auto Play Stop Reason"] and ("stopped · " .. tostring(Configuration["Auto Play Stop Reason"])) or "stopped")
    Detail = string.sub(tostring(Detail), 1, 74)
    Toggle.Text = Enabled and ("AUTO PLAY: ON · " .. string.upper(Detail))
        or ("AUTO PLAY: OFF · " .. string.upper(Detail))
    Toggle.TextColor3 = Enabled
        and Color3.fromRGB(120, 230, 130)
        or Color3.fromRGB(200, 200, 200)
end

local function UpdateBookButton()
    local Enabled = Configuration["Use Book"] == true
    BookButton:SetState(Enabled)
    BookButton.Text = Enabled and "BOOK: ON" or "BOOK: OFF"
    BookButton.TextColor3 = Enabled
        and Color3.fromRGB(120, 230, 130)
        or Color3.fromRGB(200, 200, 200)
end

local function UpdateGambitButton()
    local Selected = Configuration["Selected Gambit"] or "None"
    local DisplayName = Selected == "Crimson Azure" and "C/A"
        or Selected == "Gambit Mix" and "MIX"
        or string.upper(Selected)
    GambitButton.Text = "GAMBIT: " .. DisplayName
    GambitButton.TextColor3 = Selected ~= "None"
        and Color3.fromRGB(120, 230, 130)
        or Color3.fromRGB(200, 200, 200)
end

local function UpdateInaccuracyButton()
    local Enabled = Configuration["Inaccuracy Mode"] == true
    InaccuracyButton:SetState(Enabled)
    InaccuracyButton.Text = Enabled and "INACC: ON" or "INACC: OFF"
    InaccuracyButton.TextColor3 = Enabled
        and Color3.fromRGB(120, 230, 130)
        or Color3.fromRGB(200, 200, 200)
end

local function UpdateInaccuracyRateButton()
    local Rate = tonumber(Configuration["Inaccuracy Rate"]) or 100
    InaccuracyRateButton.Text = "RATE: " .. tostring(Rate) .. "%"
    InaccuracyRateButton.TextColor3 = Rate >= 500
        and Color3.fromRGB(255, 175, 90)
        or Color3.fromRGB(200, 200, 200)
end

local function UpdateHumanizationButton()
    local Rate = math.clamp(tonumber(Configuration["Showmanship Trigger"]) or 34, 0, 100)
    HumanizationButton.Text = "SHOWMANSHIP: " .. tostring(Rate) .. "%"
    HumanizationButton.TextColor3 = Rate > 0
        and Color3.fromRGB(145, 220, 185)
        or Color3.fromRGB(200, 200, 200)
end

local function UpdateInaccuracyProfileButton()
    if (tonumber(Configuration["Inaccuracy Rate"]) or 0) >= 500 then
        InaccuracyProfileButton.Text = "LOSS: WILD (500%)"
        InaccuracyProfileButton.TextColor3 = Color3.fromRGB(255, 175, 90)
        return
    end
    local Profile = Configuration["Inaccuracy Profile"]
    if Profile == "Random" then
        local Active = Configuration["Active Inaccuracy Profile"] or "Balanced"
        InaccuracyProfileButton.Text = "LOSS: RANDOM (" .. string.upper(Active) .. ")"
    else
        InaccuracyProfileButton.Text = "LOSS: " .. string.upper(Profile)
    end
    InaccuracyProfileButton.TextColor3 = Color3.fromRGB(200, 200, 200)
end

local function UpdateGrandmasterButton()
    local Enabled = Configuration["Grandmaster Mode"] == true
    GrandmasterButton:SetState(Enabled)
    GrandmasterButton.Text = Enabled and "GM THINK: ON" or "GM THINK: OFF"
    GrandmasterButton.TextColor3 = Enabled
        and Color3.fromRGB(120, 230, 130)
        or Color3.fromRGB(200, 200, 200)
end

local function UpdateDrawHuntButton()
    local Enabled = Configuration["Draw Hunt"] == true
    DrawHuntButton:SetState(Enabled)
    DrawHuntButton.Text = Enabled and "DRAW HUNT: ON" or "DRAW HUNT: OFF"
    DrawHuntButton.TextColor3 = Enabled
        and Color3.fromRGB(120, 190, 255)
        or Color3.fromRGB(200, 200, 200)
end

local function UpdateOpponentModelButton()
    local Enabled = Configuration["Opponent Modeling"] == true
    OpponentModelButton:SetState(Enabled)
    OpponentModelButton.Text = Enabled and "OPP MODEL: ON" or "OPP MODEL: OFF"
    OpponentModelButton.TextColor3 = Enabled
        and Color3.fromRGB(120, 210, 235)
        or Color3.fromRGB(200, 200, 200)
end

local function UpdateZugzwangButton()
    local Enabled = Configuration["Zugzwang Hunt"] == true
    ZugzwangButton:SetState(Enabled)
    ZugzwangButton.Text = Enabled and "ZUGZWANG: ON" or "ZUGZWANG: OFF"
    ZugzwangButton.TextColor3 = Enabled
        and Color3.fromRGB(140, 210, 235)
        or Color3.fromRGB(200, 200, 200)
end

local function UpdateRepetitionButton()
    local Enabled = Configuration["Repetition Strategy"] == true
    RepetitionButton:SetState(Enabled)
    RepetitionButton.Text = Enabled and "REPEATS: SMART" or "REPEATS: OFF"
    RepetitionButton.TextColor3 = Enabled
        and Color3.fromRGB(140, 225, 160)
        or Color3.fromRGB(200, 200, 200)
end

local function UpdateSecondEngineButton()

    SecondEngineButton.Text = "ENGINE PICKER: AUTO"
    SecondEngineButton.TextColor3 = Color3.fromRGB(120, 210, 235)
end

local function UpdateFiveEngineButton()
    local Enabled=Configuration["Use Five Specialists"]==true
    FiveEngineButton:SetState(Enabled)
    FiveEngineButton.Text=Enabled and "5 SPECIALISTS: ON" or "5 SPECIALISTS: OFF"
    FiveEngineButton.TextColor3=Enabled and Color3.fromRGB(145,220,170) or Color3.fromRGB(190,190,190)
    UpdateFiveSpecialistsDisplay(Configuration["Five Specialist Scores"])
end

local function UpdateMultiPVButton()
    local Enabled = Configuration["Use MultiPV"] == true
    MultiPVButton:SetState(Enabled)
    MultiPVButton.Text = Enabled and "MULTIPV CACHE: ON" or "MULTIPV CACHE: OFF"
    MultiPVButton.TextColor3 = Enabled
        and Color3.fromRGB(145, 205, 240)
        or Color3.fromRGB(200, 200, 200)
end

local function UpdateSyzygyButton()
    local Enabled = Configuration["Use Syzygy Tablebase"] == true
    Configuration.SyzygyButton:SetState(Enabled)
    Configuration.SyzygyButton.Text = Enabled and "SYZYGY TABLEBASE: ON" or "SYZYGY TABLEBASE: OFF"
end

local function UpdateSSBButton()
    local Enabled = Configuration["SSB Enabled"] ~= false
    SSBButton:SetState(Enabled)
    SSBButton.Text = Enabled and "SSB: ON · STRATEGIC RANKING + VERIFICATION"
        or "SSB: OFF · ORIGINAL ENGINE SELECTION"
end

local function UpdatePerformanceButton()
    if (tonumber(Configuration["Inaccuracy Rate"]) or 0) >= 500 then
        PerformanceButton.Text = "PLAY QUALITY: 78-90 STYLE"
        PerformanceButton.TextColor3 = Color3.fromRGB(255, 175, 90)
        return
    end
    local Target = Configuration["Performance Target"] or "Random"
    local DisplayBand = Target == "Random"
        and (Configuration["Active Performance Target"] or "90-94") or Target
    PerformanceButton.Text = "PLAY QUALITY: " .. string.upper(tostring(DisplayBand))
        .. (Configuration["Inaccuracy Mode"] == true and "" or " · INACC OFF")
    PerformanceButton.TextColor3 = Color3.fromRGB(200, 200, 200)
end

local PerformancePresets = {
    ["70-78"] = {MinDepth = 4, MaxDepth = 7, Profile = "Band70_78", AttemptRate = 100},
    ["78-84"] = {MinDepth = 5, MaxDepth = 8, Profile = "Band78_84", AttemptRate = 90},
    ["84-90"] = {MinDepth = 7, MaxDepth = 10, Profile = "Band84_90", AttemptRate = 75},
    ["90-94"] = {MinDepth = 9, MaxDepth = 13, Profile = "Band90_94", AttemptRate = 55},
    ["96-98"] = {MinDepth = 15, MaxDepth = 17, Profile = "Band96_98", AttemptRate = 18},
    ["98-100"] = {MinDepth = 17, MaxDepth = 18, Profile = "Band98_100", AttemptRate = 8},

    ["78-90"] = {MinDepth = 6, MaxDepth = 8, Profile = "Wild", AttemptRate = 100},
}

local PlayStyleOrder = {
    "Hikaru", "Magnus", "Mikhail Tal", "Garry Kasparov", "Anatoly Karpov",
    "Fabiano Caruana", "Alireza Firouzja", "Ding Liren", "Viswanathan Anand",
    "José Raúl Capablanca", "Bobby Fischer", "Judit Polgar", "Wesley So",
    "Paul Morphy", "Tigran Petrosian", "AlphaZero-inspired", "Balanced",

    "Levy", "Hans Niemann", "Grandmaster Council", "1350 Elo", "1205 Elo", "700 Elo", "1 Elo",
}

local PlayStyles = {
    Hikaru = {MinDepth=16,MaxDepth=18,Profile="Spicy",Bias="attacking",Weights={Attack=1.30,Initiative=1.30,QueenTrap=1.15,Position=0.55,Restriction=1.10,Coordination=0.75,Sacrifice=0.90,Conversion=0.45,RiskAversion=0.45},Description="Fast initiative, forcing tactics, king pressure and dynamic complications."},
    Magnus = {MinDepth=16,MaxDepth=18,Profile="Mild",Bias="positional",Weights={Attack=0.65,Initiative=0.70,QueenTrap=1.00,Position=1.25,Restriction=0.95,Coordination=1.20,Sacrifice=0.25,Conversion=1.45,RiskAversion=1.35},Description="Universal play, restriction, prophylaxis, technical conversion and endgames."},
    ["Mikhail Tal"] = {MinDepth=14,MaxDepth=17,Profile="Spicy",Bias="attacking",Weights={Attack=1.35,Initiative=1.30,QueenTrap=0.90,Position=0.45,Restriction=0.65,Coordination=0.55,Sacrifice=1.50,Conversion=0.35,RiskAversion=0.25},Description="Complications, initiative and speculative-looking sacrifices only when compensation exists."},
    ["Garry Kasparov"] = {MinDepth=16,MaxDepth=18,Profile="Spicy",Bias="dynamic",Weights={Attack=1.20,Initiative=1.20,QueenTrap=1.00,Position=0.80,Restriction=0.95,Coordination=1.00,Sacrifice=0.80,Conversion=0.80,RiskAversion=0.55},Description="Dynamic piece activity, preparation-like pressure and initiative."},
    ["Anatoly Karpov"] = {MinDepth=16,MaxDepth=18,Profile="Mild",Bias="prophylactic",Weights={Attack=0.45,Initiative=0.50,QueenTrap=1.20,Position=1.35,Restriction=1.30,Coordination=1.10,Sacrifice=0.10,Conversion=1.15,RiskAversion=1.45},Description="Restrict counterplay, exploit weak squares and improve pieces incrementally."},
    ["Fabiano Caruana"] = {MinDepth=17,MaxDepth=18,Profile="Mild",Bias="precision",Weights={Attack=0.95,Initiative=0.85,QueenTrap=0.90,Position=1.10,Restriction=0.80,Coordination=1.05,Sacrifice=0.25,Conversion=1.10,RiskAversion=1.05},Description="Precise calculation, concrete preparation-like lines and sound activity."},
    ["Alireza Firouzja"] = {MinDepth=15,MaxDepth=18,Profile="Spicy",Bias="dynamic",Weights={Attack=1.15,Initiative=1.25,QueenTrap=0.85,Position=0.65,Restriction=0.65,Coordination=0.80,Sacrifice=0.70,Conversion=0.55,RiskAversion=0.35},Description="Dynamic imbalance, initiative and active piece play."},
    ["Ding Liren"] = {MinDepth=16,MaxDepth=18,Profile="Balanced",Bias="resilient",Weights={Attack=0.80,Initiative=0.70,QueenTrap=0.95,Position=1.00,Restriction=0.95,Coordination=1.10,Sacrifice=0.35,Conversion=1.00,RiskAversion=1.00},Description="Resilient defense, accurate counterplay and flexible transitions."},
    ["Viswanathan Anand"] = {MinDepth=16,MaxDepth=18,Profile="Balanced",Bias="calculation",Weights={Attack=1.00,Initiative=1.00,QueenTrap=0.90,Position=0.90,Restriction=0.80,Coordination=0.95,Sacrifice=0.55,Conversion=0.80,RiskAversion=0.70},Description="Rapid calculation, tactical alertness and smooth piece coordination."},
    ["José Raúl Capablanca"] = {MinDepth=14,MaxDepth=17,Profile="Mild",Bias="technical",Weights={Attack=0.55,Initiative=0.50,QueenTrap=0.90,Position=1.20,Restriction=0.90,Coordination=1.15,Sacrifice=0.10,Conversion=1.50,RiskAversion=1.40},Description="Simple strong squares, clean exchanges and technical endgame play."},
    ["Bobby Fischer"] = {MinDepth=16,MaxDepth=18,Profile="Mild",Bias="precision",Weights={Attack=0.95,Initiative=0.85,QueenTrap=1.00,Position=1.00,Restriction=0.95,Coordination=1.05,Sacrifice=0.20,Conversion=1.20,RiskAversion=1.10},Description="Direct development, concrete tactics and principled endgame technique."},
    ["Judit Polgar"] = {MinDepth=15,MaxDepth=18,Profile="Spicy",Bias="attacking",Weights={Attack=1.35,Initiative=1.25,QueenTrap=0.95,Position=0.55,Restriction=0.70,Coordination=0.85,Sacrifice=0.95,Conversion=0.45,RiskAversion=0.35},Description="Direct king attacks, tactical initiative and forcing play."},
    ["Wesley So"] = {MinDepth=16,MaxDepth=18,Profile="Mild",Bias="solid",Weights={Attack=0.50,Initiative=0.55,QueenTrap=0.90,Position=1.10,Restriction=1.00,Coordination=1.15,Sacrifice=0.10,Conversion=1.20,RiskAversion=1.50},Description="Solid structure, coordination and low-risk conversion."},
    ["Paul Morphy"] = {MinDepth=13,MaxDepth=16,Profile="Spicy",Bias="development",Weights={Attack=1.25,Initiative=1.40,QueenTrap=0.75,Position=0.65,Restriction=0.70,Coordination=0.90,Sacrifice=0.65,Conversion=0.55,RiskAversion=0.45},Description="Rapid development, open lines and attack before the opponent consolidates."},
    ["Tigran Petrosian"] = {MinDepth=15,MaxDepth=18,Profile="Mild",Bias="prophylactic",Weights={Attack=0.45,Initiative=0.45,QueenTrap=1.05,Position=1.25,Restriction=1.45,Coordination=1.20,Sacrifice=0.20,Conversion=1.00,RiskAversion=1.55},Description="Prophylaxis, restriction, defensive resources and exchange control."},
    ["AlphaZero-inspired"] = {MinDepth=16,MaxDepth=18,Profile="Balanced",Bias="dynamic-positional",Weights={Attack=1.10,Initiative=1.05,QueenTrap=1.05,Position=1.00,Restriction=1.10,Coordination=1.20,Sacrifice=0.80,Conversion=0.85,RiskAversion=0.65},Description="Long-term activity, coordination, space and initiative; heuristic-inspired, not AlphaZero."},
    Balanced = {MinDepth=16,MaxDepth=18,Profile="Mild",Bias="neutral",Weights={Attack=1,Initiative=1,QueenTrap=1,Position=1,Restriction=1,Coordination=1,Sacrifice=0.5,Conversion=1,RiskAversion=1},Description="Neutral strategic ranking; zero style bonus."},
    Levy = {MinDepth=14,MaxDepth=16,Profile="Spicy",Bias="attacking",Weights={Attack=1.25,Initiative=1.15,QueenTrap=1,Position=0.5,Restriction=0.65,Coordination=0.75,Sacrifice=1.3,Conversion=0.45,RiskAversion=0.35},Description="Tactical complications and selectively compensated sacrifices."},
    ["Hans Niemann"] = {MinDepth=14,MaxDepth=16,Profile="Balanced",Bias="counterplay",Weights={Attack=0.9,Initiative=0.95,QueenTrap=0.9,Position=0.85,Restriction=0.85,Coordination=0.95,Sacrifice=0.65,Conversion=0.7,RiskAversion=0.65},Description="Counterplay and resourceful dynamic positions."},
    ["Grandmaster Council"] = {MinDepth=16,MaxDepth=18,Profile="Mild",Bias="ensemble",Weights={Attack=1,Initiative=1,QueenTrap=1,Position=1,Restriction=1,Coordination=1,Sacrifice=0.6,Conversion=1,RiskAversion=0.8},Description="Weighted tactical/positional blend over scored candidates."},
    ["1350 Elo"] = {MinDepth=8,MaxDepth=10,Profile="Balanced",Bias="steady",Weights={Attack=0.8,Initiative=0.8,QueenTrap=0.8,Position=0.8,Restriction=0.8,Coordination=0.8,Sacrifice=0.2,Conversion=0.8,RiskAversion=1.0},Description="Simpler plans and basic tactical checks."},
    ["1205 Elo"] = {MinDepth=7,MaxDepth=9,Profile="Spicy",Bias="steady",Weights={Attack=0.9,Initiative=0.9,QueenTrap=0.7,Position=0.6,Restriction=0.6,Coordination=0.6,Sacrifice=0.35,Conversion=0.5,RiskAversion=0.65},Description="More tactical inconsistency and simpler plans."},
    ["700 Elo"] = {MinDepth=5,MaxDepth=7,Profile="Loose",Bias="weak",Weights={Attack=0.65,Initiative=0.75,QueenTrap=0.45,Position=0.35,Restriction=0.4,Coordination=0.35,Sacrifice=0.15,Conversion=0.3,RiskAversion=0.25},Description="Lower-strength preset with more tactical oversights."},
    ["1 Elo"] = {MinDepth=2,MaxDepth=3,Profile="Beginner",Bias="chaotic",Weights={Attack=0.3,Initiative=0.35,QueenTrap=0.2,Position=0.15,Restriction=0.15,Coordination=0.15,Sacrifice=0.05,Conversion=0.1,RiskAversion=0.1},Description="Very weak preset; does not claim an actual Elo rating."},
}

local function UpdatePlayStyleButton()
    local Selected = Configuration["Play Style"] or "Magnus"
    PlayStyleButton.Text = Selected == "Grandmaster Council"
        and "STYLE: COUNCIL 100" or "STYLE: " .. string.upper(Selected)
    PlayStyleButton.TextColor3 = (Selected == "Magnus" or Selected == "Grandmaster Council")
        and Color3.fromRGB(120, 230, 130)
        or Color3.fromRGB(200, 200, 200)
end

local function RollMatchSettings(ForceNewBand)
    local Target = Configuration["Performance Target"] or "Random"
    if Target == "Random" then
        local ExistingBand = Configuration["Active Performance Target"]
        local ValidBands = {
            ["70-78"] = true, ["78-84"] = true, ["84-90"] = true,
            ["90-94"] = true, ["96-98"] = true, ["98-100"] = true,
        }
        if ForceNewBand ~= true and ValidBands[ExistingBand] then
            Target = ExistingBand
        else

            local Roll = math.random(1, 100)
            if Roll <= 16 then
                Target = "70-78"
            elseif Roll <= 32 then
                Target = "78-84"
            elseif Roll <= 52 then
                Target = "84-90"
            elseif Roll <= 78 then
                Target = "90-94"
            elseif Roll <= 94 then
                Target = "96-98"
            else
                Target = "98-100"
            end
        end
    end

    local HighIntensity = (tonumber(Configuration["Inaccuracy Rate"]) or 0) >= 500
    if HighIntensity then
        Target = "78-90"
    end

    local Preset = PerformancePresets[Target] or PerformancePresets["90-94"]
    local Style = PlayStyles[Configuration["Play Style"] or "Magnus"] or PlayStyles.Magnus
    Configuration["Active Performance Target"] = Target

    if not HighIntensity and Configuration["Inaccuracy Rate Manual"] ~= true then
        Configuration["Inaccuracy Rate"] = math.clamp(
            tonumber(Preset.AttemptRate) or 55, 0, 100
        )
    end

    local StyleMin = math.clamp(Style.MinDepth or Preset.MinDepth or MIN_RANDOM_DEPTH, 1, ENGINE_DEPTH)
    local StyleMax = math.clamp(Style.MaxDepth or Preset.MaxDepth, StyleMin, ENGINE_DEPTH)
    local IsEliteTarget = Target == "96-98" or Target == "98-100"
    if IsEliteTarget then
        Configuration["Current Depth"] = ENGINE_DEPTH
    elseif Configuration["Grandmaster Mode"] and StyleMax >= 12 then
        Configuration["Current Depth"] = StyleMax
    else
        Configuration["Current Depth"] = math.random(StyleMin, StyleMax)
    end

    if HighIntensity then
        Configuration["Active Inaccuracy Profile"] = "Wild"
    elseif Configuration["Inaccuracy Profile"] == "Random" then
        Configuration["Active Inaccuracy Profile"] = Preset.Profile or Style.Profile or "Balanced"
    else
        Configuration["Active Inaccuracy Profile"] = Configuration["Inaccuracy Profile"]
    end

    local BandApplied = Configuration["Inaccuracy Mode"] == true
    Configuration["Performance Band Status"] = string.format(
        "%s band · %s profile · %d%% candidate-attempt rate · %s",
        Target, tostring(Configuration["Active Inaccuracy Profile"]),
        math.floor(tonumber(Configuration["Inaccuracy Rate"]) or 0),
        BandApplied and "active" or "inaccuracy mode off"
    )
    UpdateInaccuracyRateButton()
    UpdateHumanizationButton()
    UpdateInaccuracyProfileButton()
    UpdatePerformanceButton()
end

Configuration.SelectPlayerStyle = function(Selected)
    if type(PlayStyles) ~= "table" or type(PlayStyles[Selected]) ~= "table" then
        return false
    end
    Configuration["Play Style"] = Selected
    local RollOk, RollError = pcall(RollMatchSettings)
    local StyleButtonOk, StyleButtonError = pcall(UpdatePlayStyleButton)
    local GMButtonOk, GMButtonError = pcall(UpdateGrandmasterButton)
    local Invalidate = Configuration.InvalidateAnalysis
    local InvalidateOk, InvalidateError = true, nil
    if type(Invalidate) == "function" then
        InvalidateOk, InvalidateError = pcall(Invalidate, false)
    end
    local Style = PlayStyles[Selected]
    if EngineLabel then
        EngineLabel.Text = "STYLE: " .. Selected .. "\n" .. tostring(Style.Description)
            .. "\nDepth: " .. tostring(Configuration["Current Depth"]) .. " / 18 (heuristic preference, not a guaranteed Elo)."
    end
    if not RollOk or not StyleButtonOk or not GMButtonOk or not InvalidateOk then
        warn("[MOVE ASSIST RC6] Style update warning: " .. tostring(RollError or StyleButtonError or GMButtonError or InvalidateError))
    end
    return true
end

Configuration.Set_Delay = function(Seconds)
    local Min = tonumber(Configuration["Slider Min"]) or 0
    local Max = tonumber(Configuration["Slider Max"]) or 15
    Seconds = math.clamp(tonumber(Seconds) or Configuration.Delay or 0.25, Min, Max)
    Configuration.Delay = Seconds
    DelayLabel.Text = string.format("Move delay: %.2fs", Seconds)
end

Configuration.Slide = function(Value)
    Configuration.Set_Delay(Value)
end

Configuration.Set_Delay(Configuration.Delay)
UpdateToggle()
UpdateBookButton()
UpdateGambitButton()
UpdateInaccuracyButton()
UpdateInaccuracyRateButton()
UpdateHumanizationButton()
UpdateInaccuracyProfileButton()
UpdatePerformanceButton()
UpdateDrawHuntButton()
UpdateOpponentModelButton()
UpdateZugzwangButton()
UpdateRepetitionButton()
UpdateSecondEngineButton()
UpdateMultiPVButton()
UpdateFiveEngineButton()
UpdateSyzygyButton()
UpdateSSBButton()
UpdateMultiPVDisplay()
UpdateGrandmasterButton()
UpdatePlayStyleButton()

Configuration.Clear_Arrow = function()
    pcall(function()
        App.board:setArrow("best", nil)
    end)
end

local OpeningLines = {
    {
        Name = "Italian Game",
        Moves = {"e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "f8c5", "d2d3", "g8f6"}
    },
    {
        Name = "Ruy Lopez",
        Moves = {"e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "a7a6", "b5a4", "g8f6", "e1g1", "f8e7"}
    },
    {
        Name = "Sicilian Defense",
        Moves = {"e2e4", "c7c5", "g1f3", "d7d6", "d2d4", "c5d4", "f3d4", "g8f6", "b1c3", "a7a6"}
    },
    {
        Name = "Caro-Kann Defense",
        Moves = {"e2e4", "c7c6", "d2d4", "d7d5", "b1c3", "d5e4", "c3e4", "c8f5"}
    },
    {
        Name = "French Defense",
        Moves = {"e2e4", "e7e6", "d2d4", "d7d5", "b1c3", "g8f6", "e4e5", "f6d7"}
    },
    {
        Name = "Queen's Gambit",
        Moves = {"d2d4", "d7d5", "c2c4", "e7e6", "b1c3", "g8f6", "c1g5", "f8e7"}
    },
    {
        Name = "King's Indian Defense",
        Moves = {"d2d4", "g8f6", "c2c4", "g7g6", "b1c3", "f8g7", "e2e4", "d7d6"}
    },
    {
        Name = "London System",
        Moves = {"d2d4", "d7d5", "c1f4", "g8f6", "e2e3", "e7e6"}
    },

    {
        Name = "Ruy Lopez Berlin",
        Moves = {"e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "g8f6", "e1g1", "f6e4", "d2d4", "e4d6", "b5c6", "d7c6", "d4e5"}
    },
    {
        Name = "Ruy Lopez Exchange",
        Moves = {"e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "a7a6", "b5c6", "d7c6"}
    },
    {
        Name = "Italian Two Knights",
        Moves = {"e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "g8f6", "d2d3", "f8c5", "c2c3", "d7d6", "e1g1", "e8g8", "f1e1", "a7a6"}
    },
    {
        Name = "Fried Liver Attack",
        Moves = {"e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "g8f6", "f3g5", "d7d5", "e4d5", "c6a5", "c4b5", "c7c6", "d5c6", "b7c6", "b5e2", "h7h6"}
    },
    {
        Name = "Crimson Azure Gambit · Scotch Gambit-family preparation",
        Moves = {"e2e4", "e7e5", "g1f3", "b8c6", "d2d4", "e5d4", "f1c4", "f8c5", "e1g1", "g8f6", "e4e5", "f6g4", "h2h3", "g4h6", "c2c3", "d4c3", "b1c3"}
    },
    {
        Name = "Scotch Game",
        Moves = {"e2e4", "e7e5", "g1f3", "b8c6", "d2d4", "e5d4", "f3d4", "g8f6", "b1c3", "f8b4"}
    },
    {
        Name = "Four Knights",
        Moves = {"e2e4", "e7e5", "g1f3", "b8c6", "b1c3", "g8f6", "f1b5", "f8b4", "e1g1", "e8g8"}
    },
    {
        Name = "Petrov Defense",
        Moves = {"e2e4", "e7e5", "g1f3", "g8f6", "f3e5", "d7d6", "e5f3", "f6e4", "d2d4", "d6d5", "f1d3", "b8c6", "e1g1", "f8e7"}
    },
    {
        Name = "King's Gambit",
        Moves = {"e2e4", "e7e5", "f2f4", "e5f4", "g1f3", "g7g5", "h2h4", "g5g4", "f3e5"}
    },
    {
        Name = "Vienna Game",
        Moves = {"e2e4", "e7e5", "b1c3", "g8f6", "f2f4", "d7d5", "f4e5", "f6e4", "d2d3"}
    },
    {
        Name = "Sicilian Najdorf",
        Moves = {"e2e4", "c7c5", "g1f3", "d7d6", "d2d4", "c5d4", "f3d4", "g8f6", "b1c3", "a7a6", "c1e3", "e7e5", "d4b3", "c8e6", "f2f3"}
    },
    {
        Name = "Sicilian Dragon",
        Moves = {"e2e4", "c7c5", "g1f3", "d7d6", "d2d4", "c5d4", "f3d4", "g8f6", "b1c3", "g7g6", "c1e3", "f8g7", "f2f3", "e8g8", "d1d2", "b8c6"}
    },
    {
        Name = "Sicilian Alapin",
        Moves = {"e2e4", "c7c5", "c2c3", "d7d5", "e4d5", "d8d5", "d2d4", "g8f6", "g1f3", "e7e6", "f1e2"}
    },
    {
        Name = "Sicilian Closed",
        Moves = {"e2e4", "c7c5", "b1c3", "b8c6", "g2g3", "g7g6", "f1g2", "f8g7", "d2d3", "d7d6", "f2f4", "e7e5"}
    },
    {
        Name = "French Advance",
        Moves = {"e2e4", "e7e6", "d2d4", "d7d5", "e4e5", "c7c5", "c2c3", "b8c6", "g1f3", "d8b6", "f1e2"}
    },
    {
        Name = "French Exchange",
        Moves = {"e2e4", "e7e6", "d2d4", "d7d5", "e4d5", "e6d5", "g1f3", "g8f6", "f1d3", "f8d6", "e1g1", "e8g8"}
    },
    {
        Name = "French Tarrasch",
        Moves = {"e2e4", "e7e6", "d2d4", "d7d5", "b1d2", "c7c5", "e4d5", "e6d5", "g1f3", "b8c6"}
    },
    {
        Name = "Caro-Kann Advance",
        Moves = {"e2e4", "c7c6", "d2d4", "d7d5", "e4e5", "c8f5", "g1f3", "e7e6", "f1e2", "c6c5"}
    },
    {
        Name = "Caro-Kann Exchange",
        Moves = {"e2e4", "c7c6", "d2d4", "d7d5", "e4d5", "c6d5", "f1d3", "b8c6", "c2c3", "g8f6", "h2h3"}
    },
    {
        Name = "Caro-Kann Panov",
        Moves = {"e2e4", "c7c6", "d2d4", "d7d5", "e4d5", "c6d5", "c2c4", "g8f6", "b1c3", "e7e6"}
    },
    {
        Name = "Queen's Gambit Declined",
        Moves = {"d2d4", "d7d5", "c2c4", "e7e6", "b1c3", "g8f6", "c1g5", "f8e7", "e2e3", "e8g8"}
    },
    {
        Name = "Queen's Gambit Accepted",
        Moves = {"d2d4", "d7d5", "c2c4", "d5c4", "g1f3", "g8f6", "e2e3", "e7e6", "f1c4", "c7c5", "e1g1", "a7a6"}
    },
    {
        Name = "Slav Defense",
        Moves = {"d2d4", "d7d5", "c2c4", "c7c6", "g1f3", "g8f6", "b1c3", "d5c4", "a2a4", "c8f5", "e2e3", "e7e6", "f1c4"}
    },
    {
        Name = "Nimzo-Indian",
        Moves = {"d2d4", "g8f6", "c2c4", "e7e6", "b1c3", "f8b4", "e2e3", "e8g8", "f1d3", "d7d5", "g1f3", "c7c5", "e1g1"}
    },
    {
        Name = "King's Indian",
        Moves = {"d2d4", "g8f6", "c2c4", "g7g6", "b1c3", "f8g7", "e2e4", "d7d6", "g1f3", "e8g8", "f1e2", "e7e5", "e1g1", "b8c6", "d4d5", "c6e7"}
    },
    {
        Name = "Grunfeld Defense",
        Moves = {"d2d4", "g8f6", "c2c4", "g7g6", "b1c3", "d7d5", "c4d5", "f6d5", "e2e4", "d5c3", "b2c3", "f8g7", "g1f3", "c7c5"}
    },
    {
        Name = "Dutch Defense",
        Moves = {"d2d4", "f7f5", "c2c4", "g8f6", "g2g3", "e7e6", "f1g2", "f8e7", "g1f3", "e8g8", "e1g1", "d7d6"}
    },
    {
        Name = "English Symmetrical",
        Moves = {"c2c4", "c7c5", "b1c3", "b8c6", "g2g3", "g7g6", "f1g2", "f8g7", "g1f3", "g8f6", "e1g1", "e8g8"}
    },
    {
        Name = "English Reversed Sicilian",
        Moves = {"c2c4", "e7e5", "b1c3", "g8f6", "g2g3", "d7d5", "c4d5", "f6d5", "f1g2", "d5b6"}
    },
    {
        Name = "Reti Opening",
        Moves = {"g1f3", "d7d5", "c2c4", "d5d4", "b2b4", "c7c5", "b4c5", "b8c6", "g2g3", "e7e5"}
    },
    {
        Name = "Scandinavian Defense",
        Moves = {"e2e4", "d7d5", "e4d5", "d8d5", "b1c3", "d5a5", "d2d4", "g8f6", "g1f3", "c7c6", "f1c4"}
    },
    {
        Name = "Pirc Defense",
        Moves = {"e2e4", "d7d6", "d2d4", "g8f6", "b1c3", "g7g6", "f2f4", "f8g7", "g1f3", "e8g8", "f1d3", "c7c5"}
    },
    {
        Name = "Alekhine Defense",
        Moves = {"e2e4", "g8f6", "e4e5", "f6d5", "d2d4", "d7d6", "c2c4", "d5b6", "f2f4", "c8f5", "g1f3", "e7e6"}
    },
    {
        Name = "Modern Defense",
        Moves = {"e2e4", "g7g6", "d2d4", "f8g7", "b1c3", "d7d6", "f2f4"}
    },
    {
        Name = "Benoni Defense",
        Moves = {"d2d4", "g8f6", "c2c4", "c7c5", "d4d5", "e7e6", "b1c3", "e6d5", "c4d5", "d7d6", "e2e4", "g7g6"}
    },
    {
        Name = "Budapest Gambit",
        Moves = {"d2d4", "g8f6", "c2c4", "e7e5", "d4e5", "f6g4", "g1f3", "b8c6", "c1f4", "f8b4", "b1d2", "d8e7", "a2a3", "g4e5"}
    },
    {
        Name = "Catalan Opening",
        Moves = {"d2d4", "g8f6", "c2c4", "e7e6", "g2g3", "d7d5", "f1g2", "f8e7", "g1f3", "e8g8", "e1g1", "d5c4"}
    },

    {
        Name = "Scotch Gambit Accepted",
        Moves = {"e2e4", "e7e5", "g1f3", "b8c6", "d2d4", "e5d4", "f1c4", "f8c5", "c2c3", "d4c3", "b1c3", "g8f6"}
    },
    {
        Name = "Wing Gambit",
        Moves = {"e2e4", "c7c5", "b2b4", "c5b4", "a2a3", "b4a3", "b1a3", "d7d5", "e4d5", "d8d5", "g1f3"}
    },
    {
        Name = "Staunton Gambit",
        Moves = {"d2d4", "f7f5", "e2e4", "f5e4", "b1c3", "g8f6", "c1g5", "d7d5"}
    },
    {
        Name = "From's Gambit",
        Moves = {"f2f4", "e7e5", "f4e5", "d7d6", "e5d6", "f8d6", "g1f3", "g8f6", "d2d4"}
    },
    {
        Name = "Schliemann Gambit",
        Moves = {"e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "f7f5", "e4f5", "e5e4"}
    },
    {
        Name = "Rousseau Gambit",
        Moves = {"e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "f7f5", "d2d3"}
    },
    {
        Name = "Ponziani Countergambit",
        Moves = {"e2e4", "e7e5", "g1f3", "b8c6", "c2c3", "f7f5", "d2d4", "f5e4", "f3e5"}
    },
    {
        Name = "Blumenfeld Countergambit",
        Moves = {"d2d4", "g8f6", "c2c4", "e7e6", "g1f3", "c7c5", "d4d5", "b7b5", "d5e6", "f7e6", "c4b5", "d7d5"}
    },
    {
        Name = "Cochrane Gambit",
        Moves = {"e2e4", "e7e5", "g1f3", "g8f6", "f3e5", "d7d6", "e5f7", "e8f7"}
    },
    {
        Name = "Jerome Gambit",
        Moves = {"e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "f8c5", "c4f7", "e8f7"}
    },
    {
        Name = "Tennison Gambit",
        Moves = {"g1f3", "d7d5", "e2e4", "d5e4", "f3g5", "g8f6", "d2d3", "e4d3", "f1d3"}
    },
    {
        Name = "Marshall Gambit Attack",
        Moves = {"e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "a7a6", "b5a4", "g8f6", "e1g1", "f8e7", "f1e1", "b7b5", "a4b3", "e8g8", "c2c3", "d7d5", "e4d5", "f6d5", "f3e5", "c6e5", "e1e5", "c7c6", "d2d4", "e7d6", "e5e1", "d8h4"}
    },
    {
        Name = "Milner-Barry Gambit",
        Moves = {"e2e4", "e7e6", "d2d4", "d7d5", "e4e5", "c7c5", "c2c3", "b8c6", "g1f3", "d8b6", "f1d3", "c5d4", "c3d4", "c8d7", "e1g1"}
    },

    {
        Name = "Danish Gambit Accepted",
        Moves = {"e2e4", "e7e5", "d2d4", "e5d4", "c2c3", "d4c3", "f1c4", "c3b2", "c1b2", "g8f6", "b1c3", "d7d6"}
    },
    {
        Name = "Smith-Morra Gambit",
        Moves = {"e2e4", "c7c5", "d2d4", "c5d4", "c2c3", "d4c3", "b1c3", "b8c6", "g1f3", "d7d6", "f1c4", "e7e6", "e1g1", "g8f6"}
    },
    {
        Name = "Goring Gambit",
        Moves = {"e2e4", "e7e5", "g1f3", "b8c6", "d2d4", "e5d4", "c2c3", "d4c3", "b1c3", "g8f6", "f1c4"}
    },
    {
        Name = "Blackmar-Diemer Gambit",
        Moves = {"d2d4", "d7d5", "e2e4", "d5e4", "b1c3", "g8f6", "f2f3", "e4f3", "g1f3"}
    },
    {
        Name = "Benko Gambit",
        Moves = {"d2d4", "g8f6", "c2c4", "c7c5", "d4d5", "b7b5", "c4b5", "a7a6", "b5a6", "c8a6"}
    },
    {
        Name = "Albin Countergambit",
        Moves = {"d2d4", "d7d5", "c2c4", "e7e5", "d4e5", "d5d4", "g1f3", "b8c6", "g2g3", "c8e6"}
    },
    {
        Name = "Latvian Gambit",
        Moves = {"e2e4", "e7e5", "g1f3", "f7f5", "f3e5", "d8f6", "e5c4", "f6e5", "b1c3"}
    },
    {
        Name = "Elephant Gambit",
        Moves = {"e2e4", "e7e5", "g1f3", "d7d5", "e4d5", "e5e4", "d1e2", "d8e7", "b1c3"}
    },
    {
        Name = "Stafford Gambit",
        Moves = {"e2e4", "e7e5", "g1f3", "g8f6", "f3e5", "b8c6", "e5c6", "d7c6", "d2d3", "f8c5"}
    },
    {
        Name = "Falkbeer Countergambit",
        Moves = {"e2e4", "e7e5", "f2f4", "d7d5", "e4d5", "e5e4", "d2d3", "g8f6", "d3e4", "f6e4"}
    },
    {
        Name = "Halloween Gambit",
        Moves = {"e2e4", "e7e5", "g1f3", "b8c6", "b1c3", "g8f6", "f3e5", "c6e5", "d2d4"}
    },
    {
        Name = "Englund Gambit",
        Moves = {"d2d4", "e7e5", "d4e5", "b8c6", "g1f3", "d8e7", "c1f4"}
    },
}

local OpeningMetadata = {ECO = {
    ["Italian Game"] = "C50",
    ["Ruy Lopez"] = "C60",
    ["Sicilian Defense"] = "B20",
    ["Caro-Kann Defense"] = "B10",
    ["French Defense"] = "C00",
    ["Queen's Gambit"] = "D06",
    ["King's Indian Defense"] = "E60",
    ["London System"] = "D02",
    ["Ruy Lopez Berlin"] = "C65",
    ["Ruy Lopez Exchange"] = "C68",
    ["Italian Two Knights"] = "C55",
    ["Fried Liver Attack"] = "C57",
    ["Scotch Game"] = "C45",
}}
for _, Opening in ipairs(OpeningLines) do
    Opening.ECO = OpeningMetadata.ECO[Opening.Name]
end
function OpeningMetadata.Label(Name)
    for _, Opening in ipairs(OpeningLines) do
        if Opening.Name == Name and Opening.ECO then
            return Name .. " · ECO " .. Opening.ECO
        end
    end
    return Name
end

local GambitProfiles = {
    Evans = {
        Sharp = {
            {
                Name = "Stormbreak Evans (Accepted)",
                Moves = {
                    "e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "f8c5",
                    "b2b4", "c5b4", "c2c3", "b4a5", "d2d4", "e5d4",
                    "e1g1", "d4c3", "b1c3"
                }
            },
        },
        Adaptive = {
            {
                Name = "Stormbreak Evans (Accepted: ...Ba5)",
                Moves = {
                    "e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "f8c5",
                    "b2b4", "c5b4", "c2c3", "b4a5", "d2d4", "e5d4",
                    "e1g1", "d4c3", "b1c3"
                }
            },
            {
                Name = "Stormbreak Evans (Accepted: ...Bc5)",
                Moves = {
                    "e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "f8c5",
                    "b2b4", "c5b4", "c2c3", "b4c5", "d2d4"
                }
            },
            {
                Name = "Stormbreak Evans (Declined: ...Bb6)",
                Moves = {
                    "e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "f8c5",
                    "b2b4", "c5b6", "a2a4"
                }
            },
        },
    },

    Alien = {
        Sharp = {
            {
                Name = "Alien Gambit (3.Nc3 main line)",
                Moves = {
                    "e2e4", "c7c6", "d2d4", "d7d5", "b1c3", "d5e4",
                    "c3e4", "g8f6", "e4g5", "h7h6", "g5f7", "e8f7",
                    "g1f3", "c6c5"
                }
            },
        },
        Adaptive = {
            {
                Name = "Alien Gambit (3.Nc3, ...c5 defence)",
                Moves = {
                    "e2e4", "c7c6", "d2d4", "d7d5", "b1c3", "d5e4",
                    "c3e4", "g8f6", "e4g5", "h7h6", "g5f7", "e8f7",
                    "g1f3", "c6c5"
                }
            },
            {
                Name = "Alien Gambit (3.Nc3, ...Bf5 defence)",
                Moves = {
                    "e2e4", "c7c6", "d2d4", "d7d5", "b1c3", "d5e4",
                    "c3e4", "g8f6", "e4g5", "h7h6", "g5f7", "e8f7",
                    "g1f3", "c8f5", "f3e5"
                }
            },
            {
                Name = "Alien Gambit (3.Nc3, ...e6 defence)",
                Moves = {
                    "e2e4", "c7c6", "d2d4", "d7d5", "b1c3", "d5e4",
                    "c3e4", "g8f6", "e4g5", "h7h6", "g5f7", "e8f7",
                    "g1f3", "e7e6", "c1f4"
                }
            },
            {
                Name = "Alien Gambit (3.Nd2 move order)",
                Moves = {
                    "e2e4", "c7c6", "d2d4", "d7d5", "b1d2", "d5e4",
                    "d2e4", "g8f6", "e4g5", "h7h6", "g5f7", "e8f7",
                    "g1f3", "c6c5"
                }
            },
        },
    },

    ["Crimson Azure"] = {

        Sharp = {
            {
                Name = "Crimson Azure Gambit · Scotch Gambit pressure line",
                Moves = {
                    "e2e4", "e7e5", "g1f3", "b8c6", "d2d4", "e5d4",
                    "f1c4", "f8c5", "e1g1", "g8f6", "e4e5", "f6g4",
                    "h2h3", "g4h6", "c2c3", "d4c3", "b1c3"
                }
            },
        },
        Adaptive = {
            {
                Name = "Crimson Azure Gambit · ...Bc5 branch",
                Moves = {
                    "e2e4", "e7e5", "g1f3", "b8c6", "d2d4", "e5d4",
                    "f1c4", "f8c5", "e1g1", "g8f6", "e4e5", "f6g4",
                    "h2h3", "g4h6", "c2c3", "d4c3", "b1c3"
                }
            },
            {
                Name = "Crimson Azure Gambit · ...Nf6 branch",
                Moves = {
                    "e2e4", "e7e5", "g1f3", "b8c6", "d2d4", "e5d4",
                    "f1c4", "g8f6", "e1g1", "f8e7", "e4e5", "f6g4",
                    "f1e1", "e8g8", "h2h3"
                }
            },
        },
    },
}

local MixedGambitLines = {}
local AdaptiveGambitLines = {}
local LessSoundForAdaptive = {
    ["Latvian Gambit"] = true,
    ["Elephant Gambit"] = true,
    ["Stafford Gambit"] = true,
    ["Falkbeer Countergambit"] = true,
    ["Halloween Gambit"] = true,
    ["Englund Gambit"] = true,
    ["Blackmar-Diemer Gambit"] = true,
    ["Wing Gambit"] = true,
    ["Rousseau Gambit"] = true,
    ["Ponziani Countergambit"] = true,
    ["Cochrane Gambit"] = true,
    ["Jerome Gambit"] = true,
    ["Tennison Gambit"] = true,
}
for _, Opening in ipairs(OpeningLines) do
    if string.find(Opening.Name or "", "Gambit", 1, true) then
        table.insert(MixedGambitLines, Opening)
        if not LessSoundForAdaptive[Opening.Name] then
            table.insert(AdaptiveGambitLines, Opening)
        end
    end
end
GambitProfiles["Gambit Mix"] = {
    Sharp = MixedGambitLines,
    Adaptive = AdaptiveGambitLines,
}

local function GetUCI(Entry)
    local Value
    if type(Entry) == "table" then
        Value = Entry.uci or Entry.UCI or Entry.move or Entry.Move
    elseif type(Entry) == "string" then
        Value = Entry
    end

    if type(Value) ~= "string" then
        return nil
    end

    Value = Value:lower()
    if not Value:match("^[a-h][1-8][a-h][1-8][qrbn]?$") then
        return nil
    end

    return Value
end

local STANDARD_START_FEN = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"

local function SquareToIndex(Square)
    if type(Square) ~= "string" or #Square ~= 2 then
        return nil
    end
    local File = string.byte(Square, 1) - 96
    local Rank = tonumber(Square:sub(2, 2))
    if File < 1 or File > 8 or not Rank or Rank < 1 or Rank > 8 then
        return nil
    end
    return (8 - Rank) * 8 + (File - 1)
end

local function IndexToSquare(Index)
    local File = Index % 8
    local Row = math.floor(Index / 8)
    return string.char(97 + File) .. tostring(8 - Row)
end

local function ParsePositionFen(Fen)
    if type(Fen) ~= "string" then
        return nil
    end

    local Fields = {}
    for Field in string.gmatch(Fen, "%S+") do
        table.insert(Fields, Field)
    end
    if #Fields < 4 or (Fields[2] ~= "w" and Fields[2] ~= "b") then
        return nil
    end

    local Board = {}
    local RankIndex = 0
    for RankText in string.gmatch(Fields[1], "[^/]+") do
        local FileIndex = 0
        for Token in string.gmatch(RankText, ".") do
            local Empty = tonumber(Token)
            if Empty then
                if Empty < 1 or Empty > 8 then
                    return nil
                end
                FileIndex = FileIndex + Empty
            else
                if not Token:match("^[prnbqkPRNBQK]$") or FileIndex >= 8 then
                    return nil
                end
                Board[RankIndex * 8 + FileIndex] = Token
                FileIndex = FileIndex + 1
            end
        end
        if FileIndex ~= 8 then
            return nil
        end
        RankIndex = RankIndex + 1
    end

    if RankIndex ~= 8 then
        return nil
    end

    for Index = 0, 63 do
        if Board[Index] == nil then
            Board[Index] = "."
        end
    end

    return {
        Board = Board,
        Turn = Fields[2],
        Castling = Fields[3],
        EnPassant = Fields[4],
        Halfmove = tonumber(Fields[5]) or 0,
        Fullmove = tonumber(Fields[6]) or 1,
    }
end

local function IsEnPassantCapture(State, From, To)
    if not State or State.EnPassant == "-" then
        return false
    end
    if type(From) ~= "number" or type(To) ~= "number"
    or From < 0 or From > 63 or To < 0 or To > 63 then
        return false
    end

    local Piece = State.Board[From]
    local ExpectedMover = State.Turn == "w" and "P" or "p"
    if Piece ~= ExpectedMover then
        return false
    end
    if IndexToSquare(To) ~= State.EnPassant or State.Board[To] ~= "." then
        return false
    end

    local FromRow, FromFile = math.floor(From / 8), From % 8
    local ToRow, ToFile = math.floor(To / 8), To % 8
    local Direction = State.Turn == "w" and -1 or 1
    local RequiredFromRow = State.Turn == "w" and 3 or 4
    local RequiredTargetRank = State.Turn == "w" and "6" or "3"
    if FromRow ~= RequiredFromRow
    or ToRow - FromRow ~= Direction
    or math.abs(ToFile - FromFile) ~= 1
    or State.EnPassant:sub(2, 2) ~= RequiredTargetRank then
        return false
    end

    local CapturedIndex = To + (State.Turn == "w" and 8 or -8)
    local ExpectedVictim = State.Turn == "w" and "p" or "P"
    return CapturedIndex >= 0 and CapturedIndex < 64
        and State.Board[CapturedIndex] == ExpectedVictim
end

local function IsEnPassantUci(Fen, Uci)
    local Move = GetUCI(Uci)
    local State = ParsePositionFen(Fen)
    if not Move or not State then
        return false
    end
    local From = SquareToIndex(Move:sub(1, 2))
    local To = SquareToIndex(Move:sub(3, 4))
    if From == nil or To == nil then
        return false
    end
    local Piece = State.Board[From]
    return Piece and Piece:lower() == "p"
        and State.Board[To] == "."
        and (From % 8) ~= (To % 8)
        and IndexToSquare(To) == State.EnPassant
end

local PositionKey

local function ApplyUciToFen(Fen, Uci)
    local Move = GetUCI(Uci)
    local State = ParsePositionFen(Fen)
    if not Move or not State then
        return nil
    end

    local From = SquareToIndex(Move:sub(1, 2))
    local To = SquareToIndex(Move:sub(3, 4))
    if From == nil or To == nil or From == To then
        return nil
    end

    local Board = table.clone(State.Board)
    local Piece = Board[From]
    if not Piece or Piece == "." then
        return nil
    end

    local PieceLower = Piece:lower()
    local Captured = Board[To]
    local IsCapture = Captured ~= "."

    if IsEnPassantUci(Fen, Move) then
        if not IsEnPassantCapture(State, From, To) then
            return nil
        end
        local CapturedIndex = To + (State.Turn == "w" and 8 or -8)
        Board[CapturedIndex] = "."
        IsCapture = true
    elseif PieceLower == "p" and Captured == "."
    and (From % 8) ~= (To % 8) then

        return nil
    end

    local FromFile = From % 8
    local ToFile = To % 8
    if PieceLower == "k" and math.abs(ToFile - FromFile) == 2 then
        local Row = math.floor(From / 8)
        local RookFrom = Row * 8 + (ToFile > FromFile and 7 or 0)
        local RookTo = Row * 8 + (ToFile > FromFile and 5 or 3)
        Board[RookTo] = Board[RookFrom]
        Board[RookFrom] = "."
    end

    Board[From] = "."
    local Promotion = Move:sub(5, 5)
    if Promotion ~= "" then
        Board[To] = State.Turn == "w" and Promotion:upper() or Promotion:lower()
    else
        Board[To] = Piece
    end

    local Rights = State.Castling == "-" and "" or State.Castling
    local function RemoveRight(Char)
        Rights = Rights:gsub(Char, "")
    end

    if Piece == "K" then
        RemoveRight("K")
        RemoveRight("Q")
    elseif Piece == "k" then
        RemoveRight("k")
        RemoveRight("q")
    elseif Piece == "R" then
        if From == 56 then RemoveRight("Q") end
        if From == 63 then RemoveRight("K") end
    elseif Piece == "r" then
        if From == 0 then RemoveRight("q") end
        if From == 7 then RemoveRight("k") end
    end

    if Captured == "R" then
        if To == 56 then RemoveRight("Q") end
        if To == 63 then RemoveRight("K") end
    elseif Captured == "r" then
        if To == 0 then RemoveRight("q") end
        if To == 7 then RemoveRight("k") end
    end

    local EnPassant = "-"
    if PieceLower == "p" and math.abs(To - From) == 16 then
        EnPassant = IndexToSquare((From + To) / 2)
    end

    local Halfmove = (PieceLower == "p" or IsCapture) and 0 or (State.Halfmove + 1)
    local Fullmove = State.Fullmove + (State.Turn == "b" and 1 or 0)
    local NextTurn = State.Turn == "w" and "b" or "w"

    local Ranks = {}
    for Row = 0, 7 do
        local Parts = {}
        local Empty = 0
        for File = 0, 7 do
            local Current = Board[Row * 8 + File]
            if Current == "." then
                Empty = Empty + 1
            else
                if Empty > 0 then
                    table.insert(Parts, tostring(Empty))
                    Empty = 0
                end
                table.insert(Parts, Current)
            end
        end
        if Empty > 0 then
            table.insert(Parts, tostring(Empty))
        end
        table.insert(Ranks, table.concat(Parts))
    end

    local Castling = Rights ~= "" and Rights or "-"
    return table.concat(Ranks, "/") .. " " .. NextTurn .. " " .. Castling
        .. " " .. EnPassant .. " " .. tostring(Halfmove) .. " " .. tostring(Fullmove)
end

local function BoardPieceAt(State, Square)
    local Index = SquareToIndex(Square)
    return Index ~= nil and State and State.Board and State.Board[Index] or nil
end

local function IsScholarMateGeometry(State)
    if not State or State.Turn ~= "w" then return false end
    return BoardPieceAt(State, "h5") == "Q"
        and BoardPieceAt(State, "c4") == "B"
        and BoardPieceAt(State, "e8") == "k"
        and BoardPieceAt(State, "f7") == "p"
        and BoardPieceAt(State, "g6") == "."
        and BoardPieceAt(State, "d5") == "."
        and BoardPieceAt(State, "e6") == "."
end

local function IsScholarMatingThreat(Fen)
    local State = ParsePositionFen(Fen)
    if not State or State.Turn ~= "b" then return false end

    return BoardPieceAt(State, "h5") == "Q"
        and BoardPieceAt(State, "c4") == "B"
        and BoardPieceAt(State, "e8") == "k"
        and BoardPieceAt(State, "f7") == "p"
        and BoardPieceAt(State, "g6") == "."
        and BoardPieceAt(State, "d5") == "."
        and BoardPieceAt(State, "e6") == "."
end

local function FindImmediateMateMove(Fen)
    if type(Fen) ~= "string" or type(SecondaryEngine) ~= "table"
        or type(SecondaryEngine.GetLegalMoves) ~= "function" then
        return nil, nil, false
    end
    local CheckFunction = Configuration.IsInCheck
    if type(CheckFunction) ~= "function" then
        return nil, nil, false
    end

    local ScanOk, BestMove, BestName, Complete = pcall(function()
        local RootOk, RootState = pcall(ParsePositionFen, Fen)
        if not RootOk or type(RootState) ~= "table" then return nil, nil, false end
        local LegalOk, LegalMoves = pcall(SecondaryEngine.GetLegalMoves, Fen)
        if not LegalOk or type(LegalMoves) ~= "table" then return nil, nil, false end
        if #LegalMoves == 0 then return nil, nil, true end

        local ChosenMove, ChosenName, ChosenPriority = nil, nil, -math.huge
        local ScanComplete = true
        for _, Move in ipairs(LegalMoves) do
            local ReplayOk, ChildFen = pcall(ApplyUciToFen, Fen, Move)
            local ChildStateOk, ChildState = false, nil
            if ReplayOk and type(ChildFen) == "string" then
                ChildStateOk, ChildState = pcall(ParsePositionFen, ChildFen)
            end
            if not ReplayOk or type(ChildFen) ~= "string" or not ChildStateOk or type(ChildState) ~= "table" then
                ScanComplete = false
            else
                local CheckOk, GivesCheck = pcall(CheckFunction, ChildState, ChildState.Turn)
                if not CheckOk then
                    ScanComplete = false
                elseif GivesCheck then
                    local RepliesOk, Replies = pcall(SecondaryEngine.GetLegalMoves, ChildFen)
                    if not RepliesOk or type(Replies) ~= "table" then
                        ScanComplete = false
                    elseif #Replies == 0 then
                        local GeometryOk, IsScholar = pcall(IsScholarMateGeometry, RootState)
                        IsScholar = GeometryOk and IsScholar == true and Move == "h5f7"
                        local FromOk, From = pcall(SquareToIndex, Move:sub(1, 2))
                        local MovingPiece = FromOk and From ~= nil and RootState.Board[From] or "."
                        local QueenOk, IsQueenMate = pcall(function()
                            return string.lower(tostring(MovingPiece)) == "q"
                        end)
                        IsQueenMate = QueenOk and IsQueenMate == true
                        local Priority = IsScholar and 1000 or (IsQueenMate and 100 or 50)
                        if Priority > ChosenPriority then
                            ChosenMove = Move
                            ChosenName = IsScholar and "Scholar's Mate" or (IsQueenMate and "Queen checkmate" or "Immediate checkmate")
                            ChosenPriority = Priority
                        end
                    end
                end
            end
        end
        if ChosenMove then return ChosenMove, ChosenName, true end
        return nil, nil, ScanComplete
    end)

    if not ScanOk then
        Configuration["ShadowMate Last Error"] = tostring(BestMove)
        return nil, nil, false
    end
    Configuration["ShadowMate Last Error"] = nil
    return BestMove, BestName, Complete == true
end

local function FindScholarDefenseMove(Fen, PreferredMove)
    if not IsScholarMatingThreat(Fen) then return nil, nil end
    local PreferredChild = PreferredMove and ApplyUciToFen(Fen, PreferredMove)
    if not PreferredChild then return nil, "preferred move could not be replayed for Scholar's Mate scan" end
    local ImmediateThreat, _, ThreatScanComplete = FindImmediateMateMove(PreferredChild)
    if not ImmediateThreat then
        if ThreatScanComplete ~= true then return nil, "Scholar's Mate threat scan incomplete" end
        return nil, nil
    end

    local LegalMoves = SecondaryEngine.GetLegalMoves(Fen)
    if type(LegalMoves) ~= "table" then return nil, "Scholar's Mate defense scan unavailable" end
    local BestMove, BestScore, Incomplete = nil, -math.huge, 0
    for _, Move in ipairs(LegalMoves) do
        local ChildFen = ApplyUciToFen(Fen, Move)
        if ChildFen then
            local ReplyMate, _, ReplyScanComplete = FindImmediateMateMove(ChildFen)
            if not ReplyMate and ReplyScanComplete == true then
                local Static = SecondaryEngine.EvaluatePosition(ChildFen)
                if type(Static) == "number" then

                    local BlackScore = -Static
                    if BlackScore > BestScore then
                        BestMove, BestScore = Move, BlackScore
                    end
                else
                    Incomplete = Incomplete + 1
                end
            elseif not ReplyMate then
                Incomplete = Incomplete + 1
            end
        else
            Incomplete = Incomplete + 1
        end
    end
    if BestMove then
        return BestMove, string.format("Scholar's Mate threat neutralized · legal defense verified · local score %+.2f%s",
            BestScore, Incomplete > 0 and (" · " .. tostring(Incomplete) .. " other defenses unverified") or "")
    end
    return nil, Incomplete > 0 and "Scholar's Mate defense scan incomplete; no safe move could be verified"
        or "no move could be proven to stop the immediate Scholar's Mate"
end

SecondaryEngine.FindImmediateMateMove = FindImmediateMateMove
SecondaryEngine.IsScholarMatingThreat = IsScholarMatingThreat
SecondaryEngine.FindScholarDefenseMove = FindScholarDefenseMove
SecondaryEngine.RunMatingPatternDiagnostics = function()
    local ImmediateMateFen = "r1bqkb1r/pppp1ppp/2n2n2/4p2Q/2B1P3/8/PPPP1PPP/RNB1K1NR w KQkq - 3 4"
    local ScholarThreatFen = "r1bqkbnr/pppp1ppp/2n5/4p2Q/2B1P3/8/PPPP1PPP/RNB1K1NR b KQkq - 2 3"
    local MateMove, MateName = FindImmediateMateMove(ImmediateMateFen)
    local ThreatDetected = IsScholarMatingThreat(ScholarThreatFen)
    local G6DefenseLegal = SecondaryEngine.IsLegalMove(ScholarThreatFen, "g7g6")
    local G6DefenseFen = G6DefenseLegal and ApplyUciToFen(ScholarThreatFen, "g7g6") or nil
    local G6Mate, _, G6ScanComplete = nil, nil, false
    if G6DefenseFen then G6Mate, _, G6ScanComplete = FindImmediateMateMove(G6DefenseFen) end
    local ThreatBlocked = G6Mate == nil and G6ScanComplete == true
    local Nf6BlunderFen = ApplyUciToFen(ScholarThreatFen, "g8f6")
    local Nf6Mate, _, Nf6ScanComplete = nil, nil, false
    if Nf6BlunderFen then Nf6Mate, _, Nf6ScanComplete = FindImmediateMateMove(Nf6BlunderFen) end
    local Nf6AllowsMate = Nf6Mate == "h5f7" and Nf6ScanComplete == true
    local DefenseMove = FindScholarDefenseMove(ScholarThreatFen, "g8f6")
    local DefenseFen = DefenseMove and ApplyUciToFen(ScholarThreatFen, DefenseMove) or nil
    local DefenseMate, _, DefenseScanComplete = nil, nil, false
    if DefenseFen then DefenseMate, _, DefenseScanComplete = FindImmediateMateMove(DefenseFen) end
    local DefenseBlocks = DefenseFen ~= nil and DefenseMate == nil and DefenseScanComplete == true
    return {
        ScholarMateMove = MateMove,
        ScholarMateNamed = MateName == "Scholar's Mate",
        ScholarMateFound = MateMove == "h5f7",
        ScholarThreatDetected = ThreatDetected,
        G6DefenseLegal = G6DefenseLegal,
        G6DefenseBlocksImmediateMate = ThreatBlocked,
        Nf6BlunderRecognized = Nf6AllowsMate == true,
        DefensiveReplyFound = DefenseMove ~= nil and DefenseMove ~= "g8f6",
        DefensiveReplyBlocksMate = DefenseBlocks,
        Passed = MateMove == "h5f7" and MateName == "Scholar's Mate"
            and ThreatDetected and G6DefenseLegal and ThreatBlocked
            and Nf6AllowsMate == true and DefenseMove ~= nil and DefenseMove ~= "g8f6" and DefenseBlocks,
    }
end

local function BuildHistoryPositionCounts(Session, CurrentFen)
    local CurrentKey = PositionKey(CurrentFen)
    if not CurrentKey then
        return {}
    end

    local Counts = {[PositionKey(STANDARD_START_FEN)] = 1}
    local ReplayFen = STANDARD_START_FEN
    local History = Session and Session.ucis
    if type(History) ~= "table" then
        return {[CurrentKey] = 1}
    end

    for _, Entry in ipairs(History) do
        local Uci = GetUCI(Entry)
        local NextFen = Uci and ApplyUciToFen(ReplayFen, Uci)
        if not NextFen then
            return {[CurrentKey] = 1}
        end
        ReplayFen = NextFen
        local Key = PositionKey(ReplayFen)
        Counts[Key] = (Counts[Key] or 0) + 1
    end

    if PositionKey(ReplayFen) ~= CurrentKey then
        return {[CurrentKey] = 1}
    end
    return Counts
end

local function PvReachesThreefold(CurrentFen, PvText, HistoryCounts)
    if type(PvText) ~= "string" or PvText == "" then
        return false
    end

    local Counts = table.clone(HistoryCounts or {})
    local ReplayFen = CurrentFen
    for Uci in string.gmatch(PvText, "%S+") do
        local NextFen = ApplyUciToFen(ReplayFen, Uci)
        if not NextFen then
            return false
        end
        ReplayFen = NextFen
        local Key = PositionKey(ReplayFen)
        Counts[Key] = (Counts[Key] or 0) + 1
        if Counts[Key] >= 3 then
            return true
        end
    end
    return false
end

local function IsSquareAttacked(State, Target, ByColor)
    local TargetRow = math.floor(Target / 8)
    local TargetFile = Target % 8

    for From = 0, 63 do
        local Piece = State.Board[From]
        if Piece and Piece ~= "." then
            local IsWhite = Piece == Piece:upper()
            local MatchesColor = (ByColor == "w" and IsWhite)
                or (ByColor == "b" and not IsWhite)
            if MatchesColor then
                local Kind = Piece:lower()
                local FromRow = math.floor(From / 8)
                local FromFile = From % 8
                local RowDiff = TargetRow - FromRow
                local FileDiff = TargetFile - FromFile
                local AbsRow = math.abs(RowDiff)
                local AbsFile = math.abs(FileDiff)

                if Kind == "p" then
                    local Direction = ByColor == "w" and -1 or 1
                    if RowDiff == Direction and AbsFile == 1 then
                        return true
                    end
                elseif Kind == "n" then
                    if (AbsRow == 2 and AbsFile == 1)
                    or (AbsRow == 1 and AbsFile == 2) then
                        return true
                    end
                elseif Kind == "k" then
                    if math.max(AbsRow, AbsFile) == 1 then
                        return true
                    end
                else
                    local Diagonal = AbsRow == AbsFile and AbsRow > 0
                    local Straight = (RowDiff == 0 and FileDiff ~= 0)
                        or (FileDiff == 0 and RowDiff ~= 0)
                    local Geometry = (Kind == "b" and Diagonal)
                        or (Kind == "r" and Straight)
                        or (Kind == "q" and (Diagonal or Straight))

                    if Geometry then
                        local StepRow = RowDiff == 0 and 0 or (RowDiff > 0 and 1 or -1)
                        local StepFile = FileDiff == 0 and 0 or (FileDiff > 0 and 1 or -1)
                        local Row = FromRow + StepRow
                        local File = FromFile + StepFile
                        local Clear = true
                        while Row ~= TargetRow or File ~= TargetFile do
                            if State.Board[Row * 8 + File] ~= "." then
                                Clear = false
                                break
                            end
                            Row = Row + StepRow
                            File = File + StepFile
                        end
                        if Clear then
                            return true
                        end
                    end
                end
            end
        end
    end
    return false
end

local function IsInCheck(State, Color)
    local King = Color == "w" and "K" or "k"
    local KingSquare = nil
    for Index = 0, 63 do
        if State.Board[Index] == King then
            KingSquare = Index
            break
        end
    end
    if KingSquare == nil then
        return true
    end
    return IsSquareAttacked(State, KingSquare, Color == "w" and "b" or "w")
end
Configuration.IsInCheck = IsInCheck

--// ShadowMate Core + five optional assistant engines -----------------------
-- ShadowMate is a hidden tactical layer: it is never exposed in the Autoplay
-- engine dropdown. It tracks the current FEN, mate scores, immediate mates and
-- whether a proposed move permits an immediate checkmate by the opponent.
local function GetMateSide(Fen)
    local Turn = type(Fen) == "string" and Fen:match("%s([wb])%s") or nil
    return Turn == "w" and 1 or (Turn == "b" and -1 or nil)
end

local function IsImmediateStalemate(Fen)
    local State = ParsePositionFen(Fen)
    if not State then return false end
    local Moves = SecondaryEngine.GetLegalMoves(Fen)
    return type(Moves) == "table" and #Moves == 0 and not IsInCheck(State, State.Turn)
end

local function GetMoveFacts(Fen, Move)
    local State = ParsePositionFen(Fen)
    if not State or type(Move) ~= "string" or #Move < 4 then return nil end
    local From = SquareToIndex(Move:sub(1,2))
    local To = SquareToIndex(Move:sub(3,4))
    if From == nil or To == nil then return nil end
    local Moving = State.Board[From]
    local Captured = State.Board[To]
    local IsCapture = Captured ~= "." or IsEnPassantUci(Fen, Move)
    return {
        MovingPiece = Moving, CapturedPiece = Captured,
        IsCapture = IsCapture, IsPromotion = #Move >= 5,
        From = Move:sub(1,2), To = Move:sub(3,4),
        CaptureValue = IsCapture and ({p=100,n=320,b=330,r=500,q=900})[(Captured or "."):lower()] or 0,
    }
end

-- General-purpose mate defense. It activates only when the preferred move allows
-- an immediate legal mate by the opponent; it then checks every legal root reply.
-- Classifies only automatic terminal outcomes. Checkmate is tested before any
-- move-count/repetition draw rule because checkmate takes precedence on move 150.
local function GetAutomaticTerminalKind(Fen, Occurrences, LegalMoves, State)
    State = State or ParsePositionFen(Fen)
    if not State then return nil end
    LegalMoves = LegalMoves or SecondaryEngine.GetLegalMoves(Fen)
    if type(LegalMoves) ~= "table" then return nil end
    if #LegalMoves == 0 then
        return IsInCheck(State, State.Turn) and "checkmate" or "stalemate"
    end
    if SecondaryEngine.IsInsufficientMaterial(Fen) then return "insufficient material" end
    if (tonumber(State.Halfmove) or 0) >= 150 then return "75-move automatic draw" end
    if (tonumber(Occurrences) or 0) >= 5 then return "fivefold-repetition automatic draw" end
    return nil
end

-- One opponent reply is searched for every candidate in an emergency mate
-- defense. This is intentionally a bounded tactical safety check, not a claim
-- that the full game tree or a forced mate has been solved.
local function ScoreMoveAgainstAllOpponentReplies(Fen, Move, HistoryCounts)
    if type(Move) ~= "string" or not SecondaryEngine.IsLegalMove(Fen, Move) then
        return -math.huge, 0, "illegal candidate", false
    end
    local ChildFen = ApplyUciToFen(Fen, Move)
    local ChildState = ChildFen and ParsePositionFen(ChildFen)
    if not ChildFen or not ChildState then return -math.huge, 0, "candidate replay failed", false end

    local ChildKey = PositionKey(ChildFen)
    local ChildOccurrences = ChildKey and ((HistoryCounts and HistoryCounts[ChildKey] or 0) + 1) or 1
    local OpponentReplies = SecondaryEngine.GetLegalMoves(ChildFen)
    if type(OpponentReplies) ~= "table" then return -math.huge, 0, "reply list unavailable", false end
    if #OpponentReplies == 0 then
        if IsInCheck(ChildState, ChildState.Turn) then return 100000, 0, "checkmate delivered", true end
        return 0, 0, "stalemate", true
    end
    local ChildTerminal = GetAutomaticTerminalKind(ChildFen, ChildOccurrences, OpponentReplies, ChildState)
    if ChildTerminal then
        if ChildTerminal == "checkmate" then return 100000, 0, ChildTerminal, true end
        return 0, 0, ChildTerminal, true
    end

    local WorstScore, MateReplies, Scanned = math.huge, 0, 0
    local Complete, IncompleteReason = true, nil
    for _, Reply in ipairs(OpponentReplies) do
        local ReplyFen = ApplyUciToFen(ChildFen, Reply)
        local ReplyState = ReplyFen and ParsePositionFen(ReplyFen)
        if not ReplyFen or not ReplyState then
            return -math.huge, MateReplies, "legal opponent reply could not be replayed", false
        end
        if ReplyFen and ReplyState then
            local OurReplies = SecondaryEngine.GetLegalMoves(ReplyFen)
            local Score = 0
            if type(OurReplies) == "table" and #OurReplies == 0 then
                if IsInCheck(ReplyState, ReplyState.Turn) then
                    Score = -100000
                    MateReplies = MateReplies + 1
                else
                    Score = 0
                end
            elseif type(OurReplies) ~= "table" then
                Score = -math.huge
                Complete = false
                IncompleteReason = "our legal replies unavailable after opponent move " .. tostring(Reply)
            else
                local ReplyKey = PositionKey(ReplyFen)
                local ReplyOccurrences = ReplyKey and ((HistoryCounts and HistoryCounts[ReplyKey] or 0) + 1) or 1
                local Terminal = GetAutomaticTerminalKind(ReplyFen, ReplyOccurrences, OurReplies, ReplyState)
                if Terminal == "checkmate" then
                    Score = -100000
                    MateReplies = MateReplies + 1
                elseif Terminal then
                    Score = 0
                else
                    local Static = SecondaryEngine.EvaluatePosition(ReplyFen)
                    if type(Static) == "number" then
                        Score = Static
                    else
                        Score = -math.huge
                        Complete = false
                        IncompleteReason = "position evaluation unavailable after opponent move " .. tostring(Reply)
                    end
                end
            end
            if Score < WorstScore then WorstScore = Score end
        end
        Scanned = Scanned + 1
        if Scanned % 10 == 0 then task.wait() end
    end
    if WorstScore == math.huge then WorstScore = -math.huge end
    return WorstScore, MateReplies,
        Complete and ("all " .. tostring(#OpponentReplies) .. " legal replies examined") or IncompleteReason,
        Complete
end

-- Activates only when the preferred candidate allows an immediate legal mate.
-- Full mode audits all replies; bullet mode uses a bounded direct mate-in-one filter.
local function FindImmediateMateDefenseMove(Fen, PreferredMove, Session, FastMode)
    if type(PreferredMove) ~= "string" or not SecondaryEngine.IsLegalMove(Fen, PreferredMove) then
        return nil, nil, false
    end
    local PreferredChild = ApplyUciToFen(Fen, PreferredMove)
    if not PreferredChild then return nil, "preferred move could not be replayed", false end
    local OpponentMate, _, MateScanComplete = FindImmediateMateMove(PreferredChild)
    if not OpponentMate then
        if MateScanComplete ~= true then
            return nil, "mate-threat scan incomplete after preferred move; refusing to assume it is safe", false
        end
        return nil, nil, false
    end

    local LegalMoves = SecondaryEngine.GetLegalMoves(Fen)
    if type(LegalMoves) ~= "table" then return nil, "mate-defense move list unavailable", false end

    -- Bullet mode uses a bounded exact mate-in-one filter instead of the old
    -- all-candidates x all-opponent-replies x all-our-replies audit. Rank candidate
    -- evasions cheaply, then test the most promising moves for an immediate mate.
    -- In check, inspect every legal evasion; otherwise cap the emergency probe.
    if FastMode == true then
        local RootState = ParsePositionFen(Fen)
        local RootInCheck = RootState and IsInCheck(RootState, RootState.Turn) or false
        local Ranked = {}
        for _, Move in ipairs(LegalMoves) do
            local CandidateFen = ApplyUciToFen(Fen, Move)
            if CandidateFen then
                local Static = SecondaryEngine.EvaluatePosition(CandidateFen)
                Ranked[#Ranked + 1] = {
                    Move = Move, Fen = CandidateFen,
                    Score = type(Static) == "number" and -Static or -math.huge,
                }
            end
        end
        table.sort(Ranked, function(A, B) return A.Score > B.Score end)
        local ProbeLimit = RootInCheck and #Ranked or math.min(10, #Ranked)
        local IncompleteFast, UnsafeFast = 0, 0
        local BestUnsafe, BestUnverified = nil, nil
        for Index = 1, ProbeLimit do
            local Candidate = Ranked[Index]
            local OpponentMateMove, _, ScanComplete = FindImmediateMateMove(Candidate.Fen)
            if ScanComplete == true then
                if not OpponentMateMove then
                    return Candidate.Move, string.format(
                        "bullet mate-defense · checked %d candidate(s) · selected %s",
                        Index, Candidate.Move), true
                end
                UnsafeFast = UnsafeFast + 1
                if not BestUnsafe then BestUnsafe = Candidate end
            else
                IncompleteFast = IncompleteFast + 1
                if not BestUnverified then BestUnverified = Candidate end
            end
        end
        if BestUnverified then
            return BestUnverified.Move, string.format(
                "bullet resistance · best unverified alternative %s · %d candidate scan(s) incomplete",
                BestUnverified.Move, IncompleteFast), false
        end
        if BestUnsafe then
            return BestUnsafe.Move, string.format(
                "bullet resistance · %d candidate(s) still allow immediate mate · selected least-bad %s",
                UnsafeFast, BestUnsafe.Move), false
        end
        return nil, "bullet mate-defense scan incomplete · " .. tostring(IncompleteFast)
            .. " candidate(s) unverified", false
    end

    local HistoryCounts = BuildHistoryPositionCounts(Session, Fen)
    local SafeMove, SafeScore = nil, -math.huge
    local FallbackMove, FallbackMateReplies, FallbackStatic = nil, math.huge, -math.huge
    local SafeCount, CompleteCount, Scanned, IncompleteCount = 0, 0, 0, 0
    for _, Move in ipairs(LegalMoves) do
        local Score, MateReplies, BranchStatus, Complete = ScoreMoveAgainstAllOpponentReplies(Fen, Move, HistoryCounts)
        if Complete ~= true then
            IncompleteCount = IncompleteCount + 1
        else
            CompleteCount = CompleteCount + 1
        end
        if Complete == true and Score > -100000 then
            SafeCount = SafeCount + 1
            if Score > SafeScore then SafeMove, SafeScore = Move, Score end
        elseif Complete == true then
            local ChildFen = ApplyUciToFen(Fen, Move)
            local Static = ChildFen and SecondaryEngine.EvaluatePosition(ChildFen)
            local RootStatic = type(Static) == "number" and -Static or -math.huge
            if MateReplies < FallbackMateReplies
                or (MateReplies == FallbackMateReplies and RootStatic > FallbackStatic) then
                FallbackMove, FallbackMateReplies, FallbackStatic = Move, MateReplies, RootStatic
            end
        end
        Scanned = Scanned + 1
        if Scanned % 5 == 0 then task.wait() end
    end
    if SafeMove then
        local CoverageNote = IncompleteCount > 0
            and (" · " .. tostring(IncompleteCount) .. " candidate(s) unverified") or ""
        return SafeMove, string.format(
            "ShadowMate checked every opponent reply for %d/%d candidate moves · %d mate-safe choice(s) · selected %s · score %+.2f%s",
            CompleteCount, #LegalMoves, SafeCount, SafeMove, SafeScore, CoverageNote), true
    end
    if FallbackMove then
        local VerificationNote = IncompleteCount > 0
            and (" · " .. tostring(IncompleteCount) .. " alternative candidate branch(es) unverified") or ""
        return FallbackMove, string.format(
            "no move avoids the verified immediate mating threat · least-bad fully scanned resistance %s%s",
            FallbackMove, VerificationNote), false
    end
    if IncompleteCount > 0 then
        return nil, "ShadowMate found an immediate mating threat, but " .. tostring(IncompleteCount)
            .. " candidate branch(es) could not be fully verified; refusing to label an unverified move safe", false
    end
    return nil, "ShadowMate detected an immediate mating threat; no legal defensive candidate was available", false
end

local function RunTacticalScout(Fen)
    local LegalOk, LegalMoves = pcall(SecondaryEngine.GetLegalMoves, Fen)
    local RootState = ParsePositionFen(Fen)
    if not LegalOk or type(LegalMoves) ~= "table" or not RootState then
        return nil, "board or legal-move list unavailable"
    end
    local Results, Scanned, Incomplete = {}, 0, 0
    for _, Move in ipairs(LegalMoves) do
        local ChildFen = ApplyUciToFen(Fen, Move)
        local ChildState = ChildFen and ParsePositionFen(ChildFen)
        if ChildFen and ChildState then
            local Facts = GetMoveFacts(Fen, Move) or {}
            local GivesCheck = IsInCheck(ChildState, ChildState.Turn)
            local ReplyOk, Replies = pcall(SecondaryEngine.GetLegalMoves, ChildFen)
            local EvalOk, Static = pcall(SecondaryEngine.EvaluatePosition, ChildFen)
            if ReplyOk and type(Replies) == "table" and EvalOk and type(Static) == "number" then
                local IsMate = GivesCheck and #Replies == 0
                local RootScore = -Static
                local Priority = RootScore + (GivesCheck and 0.12 or 0)
                    + (Facts.IsCapture and math.min(0.08,(Facts.CaptureValue or 0)/12000) or 0)
                    + (Facts.IsPromotion and 0.20 or 0)
                if IsMate then Priority = 100000 end
                Results[#Results + 1] = {Move=Move, Score=RootScore, Priority=Priority,
                    GivesCheck=GivesCheck, IsMate=IsMate, IsCapture=Facts.IsCapture,
                    IsPromotion=Facts.IsPromotion, CapturedPiece=Facts.CapturedPiece,
                    ReplyScanVerified=true, EvaluationVerified=true}
            else
                Incomplete = Incomplete + 1
            end
        else
            Incomplete = Incomplete + 1
        end
        Scanned = Scanned + 1
        if Scanned % 12 == 0 then task.wait() end
    end
    table.sort(Results, function(A,B) return A.Priority > B.Priority end)
    return {Candidates=Results, BestMove=Results[1] and Results[1].Move or nil,
        Scanned=#LegalMoves, IncompleteMoves=Incomplete, ScanComplete=Incomplete == 0,
        ForcingCount=(function() local N=0 for _,R in ipairs(Results) do if R.GivesCheck or R.IsCapture or R.IsPromotion then N=N+1 end end return N end)()}
end

-- Scans every legal reply to one proposed move. Scores after the reply are from
-- our side-to-move POV, so the lowest score is the opponent's strongest reply.
local function RunOpponentReader(Fen, Move)
    if type(Move) ~= "string" or not SecondaryEngine.IsLegalMove(Fen, Move) then
        return nil, "choose a legal candidate move first"
    end
    local AfterOurMove = ApplyUciToFen(Fen, Move)
    if not AfterOurMove then return nil, "candidate could not be replayed" end
    local ReplyOk, Replies = pcall(SecondaryEngine.GetLegalMoves, AfterOurMove)
    if not ReplyOk or type(Replies) ~= "table" then return nil, "opponent reply list unavailable" end
    if #Replies == 0 then
        local AfterState = ParsePositionFen(AfterOurMove)
        local IsMate = AfterState ~= nil and IsInCheck(AfterState, AfterState.Turn)
        return {Move=Move, ReplyCount=0, IsMate=IsMate, IsStalemate=not IsMate,
            ScanComplete=true, OpponentCanMate=false,
            Summary=IsMate and "the move checkmates" or "the move ends in stalemate"}
    end
    local WorstReply, WorstScore, WorstCheck, WorstMate = nil, math.huge, false, false
    local CheckCount, Scanned, Incomplete = 0, 0, 0
    for _, Reply in ipairs(Replies) do
        local ReplyFen = ApplyUciToFen(AfterOurMove, Reply)
        local ReplyState = ReplyFen and ParsePositionFen(ReplyFen)
        if ReplyFen and ReplyState then
            local GivesCheck = IsInCheck(ReplyState, ReplyState.Turn)
            local OurRepliesOk, OurReplies = pcall(SecondaryEngine.GetLegalMoves, ReplyFen)
            local EvalOk, Static = pcall(SecondaryEngine.EvaluatePosition, ReplyFen)
            if OurRepliesOk and type(OurReplies) == "table" and EvalOk and type(Static) == "number" then
                local IsMate = GivesCheck and #OurReplies == 0
                local Score = IsMate and -100000 or Static
                if GivesCheck then CheckCount = CheckCount + 1 end
                if Score < WorstScore then
                    WorstScore, WorstReply, WorstCheck, WorstMate = Score, Reply, GivesCheck, IsMate
                end
            else
                Incomplete = Incomplete + 1
            end
        else
            Incomplete = Incomplete + 1
        end
        Scanned = Scanned + 1
        if Scanned % 12 == 0 then task.wait() end
    end
    local ScanComplete = Incomplete == 0
    local MateStatus = nil
    if WorstMate then MateStatus = true elseif ScanComplete then MateStatus = false end
    local Summary = WorstMate and "verified opponent checkmating reply found"
        or (not ScanComplete and ("reply scan incomplete · "..Incomplete.." branch(es) unverified")
        or (WorstReply and ("strongest reply "..WorstReply.." · "..CheckCount.." checking replies") or "no reply scored"))
    return {Move=Move, ReplyCount=#Replies, Scanned=Scanned, IncompleteReplies=Incomplete,
        ScanComplete=ScanComplete, WorstReply=WorstReply, WorstScore=WorstScore,
        WorstReplyGivesCheck=WorstCheck, OpponentCanMate=MateStatus,
        CheckingReplies=CheckCount, Summary=Summary}
end

local function RunDefenseGuard(Fen, PreferredMove, Session)
    local Move, Reason, IsSafe = FindImmediateMateDefenseMove(Fen, PreferredMove, Session)
    if Move then return {Move=Move, Reason=Reason, ThreatBlocked=IsSafe == true, EmergencyFallback=IsSafe ~= true} end
    return {Move=nil, Reason=Reason or "no immediate mate threat found", ThreatBlocked=false, EmergencyFallback=false}
end

-- Distinguishes guaranteed automatic draws from claimable opportunities. It
-- checks checkmate first, then stalemate/dead positions, 75 moves and fivefold.
local function RunEndgameDrawHunter(Fen, Session, PreferredMove)
    local RootEval = SecondaryEngine.EvaluatePosition(Fen)
    local LegalMoves = SecondaryEngine.GetLegalMoves(Fen)
    local RootState = ParsePositionFen(Fen)
    if type(LegalMoves) ~= "table" or not RootState then return nil, "position unavailable" end
    local IsLosing = type(RootEval) == "number" and RootEval <= -3.0
    local HistoryCounts = BuildHistoryPositionCounts(Session, Fen)
    local AutoDrawMove, AutoDrawKind, AutoDrawScore = nil, nil, -math.huge
    local ClaimMove, ClaimKind, ClaimScore = nil, nil, -math.huge
    local WinningMateMove = nil
    local ResistanceCandidates, Scanned = {}, 0

    for _, Move in ipairs(LegalMoves) do
        local ChildFen = ApplyUciToFen(Fen, Move)
        local ChildState = ChildFen and ParsePositionFen(ChildFen)
        if ChildFen and ChildState then
            local Replies = SecondaryEngine.GetLegalMoves(ChildFen)
            local IsCheck = IsInCheck(ChildState, ChildState.Turn)
            local IsMate = type(Replies) == "table" and #Replies == 0 and IsCheck
            local IsStalemate = type(Replies) == "table" and #Replies == 0 and not IsCheck
            local Key = PositionKey(ChildFen)
            local Occurrences = Key and ((HistoryCounts[Key] or 0) + 1) or 1
            local DrawKind = nil
            local Static = SecondaryEngine.EvaluatePosition(ChildFen)
            local RootScore = type(Static) == "number" and -Static or -9999

            if IsMate then
                if not WinningMateMove then WinningMateMove = Move end
                RootScore = 100000
            elseif IsStalemate then
                DrawKind = "immediate stalemate"
                RootScore = 0
            elseif SecondaryEngine.IsInsufficientMaterial(ChildFen) then
                DrawKind = "insufficient material"
                RootScore = 0
            elseif (tonumber(ChildState.Halfmove) or 0) >= 150 then
                DrawKind = "75-move automatic draw"
                RootScore = 0
            elseif Occurrences >= 5 then
                DrawKind = "fivefold-repetition automatic draw"
                RootScore = 0
            elseif Occurrences >= 3 then
                DrawKind = "threefold-repetition claim opportunity"
            elseif (tonumber(ChildState.Halfmove) or 0) >= 100 then
                DrawKind = "50-move rule claim opportunity"
            end

            if DrawKind and (DrawKind == "immediate stalemate" or DrawKind == "insufficient material"
                or DrawKind == "75-move automatic draw" or DrawKind == "fivefold-repetition automatic draw") then
                if RootScore > AutoDrawScore then
                    AutoDrawMove, AutoDrawKind, AutoDrawScore = Move, DrawKind, RootScore
                end
            elseif DrawKind and (DrawKind == "threefold-repetition claim opportunity"
                or DrawKind == "50-move rule claim opportunity") then
                if RootScore > ClaimScore then ClaimMove, ClaimKind, ClaimScore = Move, DrawKind, RootScore end
            end

            ResistanceCandidates[#ResistanceCandidates + 1] = {Move=Move, Score=RootScore, ChildFen=ChildFen, IsMate=IsMate}
        end
        Scanned = Scanned + 1
        if Scanned % 10 == 0 then task.wait() end
    end

    table.sort(ResistanceCandidates, function(A,B) return A.Score > B.Score end)
    local BestResistance, BestResistanceScore, MateThreatFree = nil, -math.huge, false
    local SafetyChecks = 0
    if IsLosing then
        -- Only spend the extra opponent-mate scan when a draw/resistance search
        -- is relevant. Screen the strongest five candidates against immediate mate.
        for _, Candidate in ipairs(ResistanceCandidates) do
            if Candidate.IsMate then
                BestResistance, BestResistanceScore = Candidate.Move, 100000
                MateThreatFree = true
                break
            end
            if SafetyChecks >= 5 then break end
            SafetyChecks = SafetyChecks + 1
            local OpponentMate, _, MateScanComplete = FindImmediateMateMove(Candidate.ChildFen)
            if not OpponentMate and MateScanComplete == true then
                BestResistance, BestResistanceScore, MateThreatFree = Candidate.Move, Candidate.Score, true
                break
            end
        end
    elseif ResistanceCandidates[1] then
        BestResistance, BestResistanceScore = ResistanceCandidates[1].Move, ResistanceCandidates[1].Score
    end
    if not BestResistance and ResistanceCandidates[1] then
        BestResistance, BestResistanceScore = ResistanceCandidates[1].Move, ResistanceCandidates[1].Score
    end
    local SuggestedMove = WinningMateMove
        or ((IsLosing and AutoDrawMove) and AutoDrawMove)
        or BestResistance
    local Summary = (WinningMateMove and ("winning checkmate found · " .. WinningMateMove))
        or (AutoDrawMove and (AutoDrawKind .. " · automatic draw after " .. AutoDrawMove))
        or (ClaimMove and (ClaimKind .. " · a claim action may be required after " .. ClaimMove))
        or (IsLosing and BestResistance and (MateThreatFree and "no automatic draw found · safest scanned resistance " or "no automatic draw found · least-bad resistance ") .. BestResistance)
        or "no immediate draw resource detected"

    return {IsLosing=IsLosing, RootEvaluation=RootEval, Scanned=#LegalMoves,
        WinningMateMove=WinningMateMove,
        -- DrawMove is retained for older UI consumers but now means automatic draw only.
        DrawMove=AutoDrawMove, DrawKind=AutoDrawKind, DrawScore=AutoDrawScore,
        AutoDrawMove=AutoDrawMove, AutoDrawKind=AutoDrawKind, AutoDrawScore=AutoDrawScore,
        ClaimMove=ClaimMove, ClaimKind=ClaimKind, ClaimScore=ClaimScore,
        ResistanceMove=BestResistance, ResistanceScore=BestResistanceScore,
        ResistanceMateThreatChecked=MateThreatFree, ResistanceSafetyChecks=SafetyChecks,
        SuggestedMove=SuggestedMove, Summary=Summary}
end

local function RunHintEngine(Fen, Tactical, Opponent, Defense, Draw, Session)
    Tactical = Tactical or RunTacticalScout(Fen)
    if type(Tactical) ~= "table" then return nil, "tactical candidates unavailable" end

    local Choice = Tactical.BestMove
    local Note = Tactical.ScanComplete == false
        and ("partial tactical scan · " .. tostring(Tactical.IncompleteMoves or 0) .. " candidate(s) unverified")
        or "top tactical / positional candidate from the legal move scan"
    -- Independently re-check the candidate even when the Opponent Reader and
    -- Defense Guard toggles are off; the Hint Engine must not endorse a move
    -- that permits a verified one-move checkmate.
    local CandidateMatingReply, CandidateMatingScanComplete = nil, Tactical.ScanComplete ~= false
    if type(Tactical.BestMove) == "string" and SecondaryEngine.IsLegalMove(Fen, Tactical.BestMove) then
        local CandidateChild = ApplyUciToFen(Fen, Tactical.BestMove)
        if CandidateChild then
            local CandidateMatingName, CandidateMatingScanCompleteValue
            CandidateMatingReply, CandidateMatingName, CandidateMatingScanCompleteValue = FindImmediateMateMove(CandidateChild)
            CandidateMatingScanComplete = CandidateMatingScanCompleteValue == true
        else
            CandidateMatingScanComplete = false
        end
    end
    local HasMateThreat = (Opponent and Opponent.OpponentCanMate == true)
        or (Defense and Defense.EmergencyFallback == true)
        or (CandidateMatingReply ~= nil)

    if not CandidateMatingScanComplete and not HasMateThreat then
        Choice = nil
        Note = "warning: immediate-mate scan did not complete; no candidate can be certified safe"
    elseif HasMateThreat then
        local SafeDefense, DefenseReason = nil, nil
        local DefenseIsSafe = false
        if Defense and Defense.Move then
            SafeDefense, DefenseReason = Defense.Move, Defense.Reason
            DefenseIsSafe = Defense.ThreatBlocked == true
        else
            SafeDefense, DefenseReason, DefenseIsSafe = FindImmediateMateDefenseMove(Fen, Tactical.BestMove, Session)
        end
        if SafeDefense then
            Choice = SafeDefense
            Note = DefenseIsSafe and (DefenseReason or "selected a reply-safe defense against immediate mate")
                or (DefenseReason or "no safe defense confirmed · least-bad legal resistance selected")
        else
            -- Do not print a falsely reassuring move recommendation after a
            -- verified opponent mate was found and no safe reply was confirmed.
            Choice = nil
            Note = "warning: opponent has a verified immediate mate threat; no one-move safe defense was confirmed"
        end
    elseif Defense and Defense.ThreatBlocked and Defense.Move then
        Choice, Note = Defense.Move, Defense.Reason or "mate threat blocked"
    elseif Draw and Draw.WinningMateMove then
        Choice, Note = Draw.WinningMateMove, "verified immediate checkmate"
    elseif Draw and Draw.IsLosing and Draw.AutoDrawMove then
        Choice, Note = Draw.AutoDrawMove, Draw.Summary or "automatic draw resource found while losing"
    elseif Opponent and Opponent.WorstReply then
        Note = "review opponent's strongest reply: " .. tostring(Opponent.WorstReply)
    end

    if Draw and Draw.ClaimMove then
        Note = Note .. " · possible draw claim: " .. tostring(Draw.ClaimKind) .. " after " .. tostring(Draw.ClaimMove)
    end
    return {Move=Choice, Reason=Note, CandidateCount=#(Tactical.Candidates or {}),
        TopMoves=(function() local T={} for I=1,math.min(3,#(Tactical.Candidates or {})) do local C=Tactical.Candidates[I] T[#T+1]=C.Move..(C.IsMate and "#" or (C.GivesCheck and "+" or "")) end return T end)()}
end

local RunShadowMateCore -- forward declaration so the assistant suite can invoke the hidden coordinator

local function RunAssistantEngineSuite(Fen, Session, PreferredMove)
    local Results = {Fen=Fen, CapturedAt=os.clock(), PreferredMove=PreferredMove}
    local function RunEnabled(Key, Function, ...)
        if not Configuration[Key] then return nil end
        local Ok, Data, ErrorMessage = pcall(Function, ...)
        if not Ok then return {Error=tostring(Data)} end
        if type(Data) ~= "table" then return {Error=tostring(ErrorMessage or "no result")} end
        return Data
    end
    Results.TacticalScout = RunEnabled("Use Tactical Scout", RunTacticalScout, Fen)
    local TacticalMove = PreferredMove or (Results.TacticalScout and Results.TacticalScout.BestMove)
    Results.OpponentReader = RunEnabled("Use Opponent Reader", RunOpponentReader, Fen, TacticalMove)
    Results.DefenseGuard = RunEnabled("Use Defense Guard", RunDefenseGuard, Fen, TacticalMove, Session)
    Results.DrawHunter = RunEnabled("Use Endgame Draw Hunter", RunEndgameDrawHunter, Fen, Session, TacticalMove)
    Results.HintEngine = RunEnabled("Use Hint Engine", RunHintEngine, Fen, Results.TacticalScout, Results.OpponentReader, Results.DefenseGuard, Results.DrawHunter, Session)
    local ShadowPreferred = PreferredMove or (Results.TacticalScout and Results.TacticalScout.BestMove)
    if RunShadowMateCore then
        local ShadowOk, ShadowData = pcall(RunShadowMateCore, Fen, ShadowPreferred, Session, nil)
        Results.ShadowMate = ShadowOk and ShadowData or {Error=tostring(ShadowData)}
    end
    if Results.ShadowMate and Results.ShadowMate.Move
        and (Results.ShadowMate.Kind == "mate" or Results.ShadowMate.Kind == "defense" or Results.ShadowMate.Kind == "resistance") then
        Results.SuggestedMove = Results.ShadowMate.Move
    elseif Results.TacticalScout and Results.TacticalScout.BestMove
        and Results.TacticalScout.Candidates and Results.TacticalScout.Candidates[1]
        and Results.TacticalScout.Candidates[1].IsMate then
        Results.SuggestedMove = Results.TacticalScout.BestMove
    elseif Results.DrawHunter and Results.DrawHunter.WinningMateMove then
        Results.SuggestedMove = Results.DrawHunter.WinningMateMove
    elseif Results.DefenseGuard and Results.DefenseGuard.Move then
        Results.SuggestedMove = Results.DefenseGuard.Move
    elseif Results.DrawHunter and Results.DrawHunter.IsLosing and Results.DrawHunter.AutoDrawMove then
        Results.SuggestedMove = Results.DrawHunter.AutoDrawMove
    elseif Results.HintEngine and Results.HintEngine.Move then
        Results.SuggestedMove = Results.HintEngine.Move
    elseif Results.OpponentReader and Results.OpponentReader.OpponentCanMate then
        -- Do not fall back to the known unsafe tactical candidate.
        Results.SuggestedMove = nil
    else
        Results.SuggestedMove = TacticalMove
    end
    return Results
end

local function CommitAssistantEngineResults(Fen, Session, Results)
    if type(Results) ~= "table" or Results.Fen ~= Fen then return false end
    local Snapshot = {Fen=Fen, Session=Session, CapturedAt=Results.CapturedAt}
    Configuration["Assistant Board Snapshots"] = {
        ShadowMate=table.clone(Snapshot),
        TacticalScout=table.clone(Snapshot), OpponentReader=table.clone(Snapshot),
        DefenseGuard=table.clone(Snapshot), DrawHunter=table.clone(Snapshot),
        HintEngine=table.clone(Snapshot)}
    local Draw = Results.DrawHunter or {}
    Configuration["Draw Hunter Claim Hint"] = Draw.ClaimMove and {
        Move=Draw.ClaimMove, Kind=Draw.ClaimKind, RequiresClaim=true,
        CapturedAt=Results.CapturedAt, Fen=Fen, Session=Session} or nil
    Configuration["Assistant Engines Results"] = Results
    local EnabledCount, FailedCount = 0, 0
    for _, Key in ipairs({"TacticalScout", "OpponentReader", "DefenseGuard", "DrawHunter", "HintEngine"}) do
        if type(Results[Key]) == "table" then
            if Results[Key].Error then FailedCount = FailedCount + 1 else EnabledCount = EnabledCount + 1 end
        end
    end
    Configuration["Assistant Engines Status"] = string.format(
        "analysis complete · %d/5 optional assistants succeeded · %d failed/unavailable · ShadowMate %s",
        EnabledCount, FailedCount, tostring(Results.ShadowMate and Results.ShadowMate.Kind or "tracking"))
    return true
end

-- Exact one-candidate mate-in-two verification. Every legal opponent reply must
-- leave a legal checkmate-in-one for the original mover; unknown/replay-failed
-- branches invalidate the proof rather than being silently skipped.
local function VerifyForcedMateInTwo(Fen, CandidateMove)
    if type(CandidateMove)~="string" or not SecondaryEngine.IsLegalMove(Fen,CandidateMove) then
        return nil,"candidate is not legal"
    end
    local ChildFen=ApplyUciToFen(Fen,CandidateMove)
    if not ChildFen then return nil,"candidate replay failed" end
    local OpponentMoves=SecondaryEngine.GetLegalMoves(ChildFen)
    if type(OpponentMoves)~="table" then return nil,"opponent move list unavailable" end
    local ChildState=ParsePositionFen(ChildFen)
    if not ChildState then return nil,"candidate position unavailable" end
    if #OpponentMoves==0 then
        if IsInCheck(ChildState,ChildState.Turn) then return {Move=CandidateMove,PV={CandidateMove},Mate=1} end
        return nil,"candidate only stalemates"
    end
    local Replies,Scanned={},0
    for _,OpponentMove in ipairs(OpponentMoves) do
        local ReplyFen=ApplyUciToFen(ChildFen,OpponentMove)
        if not ReplyFen then return nil,"opponent reply replay failed" end
        local MateMove, _, MateScanComplete=FindImmediateMateMove(ReplyFen)
        if not MateMove then
            if MateScanComplete ~= true then return nil,"mate-in-one scan incomplete after an opponent reply" end
            return nil,"not every opponent reply permits immediate mate"
        end
        Replies[#Replies+1]={Opponent=OpponentMove,Mate=MateMove}
        Scanned=Scanned+1
        if Scanned%8==0 then task.wait() end
    end
    return {Move=CandidateMove,PV={CandidateMove},ReplyMates=Replies,
        OpponentRepliesChecked=#OpponentMoves,Mate=2}
end

RunShadowMateCore = function(Fen, PreferredMove, Session, EngineResult)
    local Snapshot = {Fen=Fen, Session=Session, CapturedAt=os.clock(), PreferredMove=PreferredMove,
        Mate=EngineResult and EngineResult.Mate, Evaluation=EngineResult and EngineResult.Evaluation}
    Configuration["ShadowMate Last FEN"] = Fen
    Configuration["ShadowMate Last Move"] = PreferredMove
    Configuration["ShadowMate Last Mate"] = EngineResult and EngineResult.Mate or nil
    Configuration["ShadowMate Last Scan"] = Snapshot.CapturedAt
    Configuration["ShadowMate Snapshot"] = Snapshot
    local MateMove, MateName, MateScanComplete = FindImmediateMateMove(Fen)
    if MateMove then
        Configuration["ShadowMate Status"] = "mate found · "..tostring(MateName).." · "..MateMove
        Snapshot.ImmediateMate = MateMove
        Snapshot.MateScanComplete = true
        return {Move=MateMove, Kind="mate", Name=MateName, Reason="ShadowMate verified a legal immediate checkmate: "..tostring(MateName)}
    end
    Snapshot.MateScanComplete = MateScanComplete == true
    if MateScanComplete ~= true then
        Configuration["ShadowMate Status"] = "mate scan incomplete · no mate-free conclusion issued"
        return {Move=nil, Kind="unverified", Reason=Configuration["ShadowMate Status"]}
    end
    local MateScore=tonumber(EngineResult and EngineResult.Mate)
    local MateForBot=MateScore and (MateScore*(GetMateSide(Fen) or 1)) or nil
    if MateForBot and MateForBot>0 and MateForBot<=2 and type(PreferredMove)=="string" then
        local MateProof, MateProofError=VerifyForcedMateInTwo(Fen,PreferredMove)
        if MateProof then
            Snapshot.ForcedMateInTwo=MateProof
            Configuration["ShadowMate Status"]="forced mate in two independently verified · "..PreferredMove
            return {Move=PreferredMove,Kind="mate",Mate=2,Proof=MateProof,
                Reason="all "..tostring(MateProof.OpponentRepliesChecked).." legal opponent replies still permit immediate mate"}
        else
            Configuration["ShadowMate Status"]="engine mate claim not confirmed by mate-in-two proof · "..tostring(MateProofError)
        end
    end
    local DefenseMove, DefenseReason, DefenseIsSafe = FindImmediateMateDefenseMove(Fen, PreferredMove, Session)
    if DefenseMove then
        Configuration["ShadowMate Status"] = DefenseIsSafe and ("opponent mate threat blocked · "..DefenseMove)
            or ("no safe defense · least-bad resistance · "..DefenseMove)
        Snapshot.DefenseMove = DefenseMove
        Snapshot.DefenseIsSafe = DefenseIsSafe == true
        return {Move=DefenseMove, Kind=DefenseIsSafe and "defense" or "resistance", Reason=DefenseReason}
    end
    if EngineResult and tonumber(EngineResult.Mate) then
        local Side = GetMateSide(Fen) or 1
        local MateForBot = tonumber(EngineResult.Mate) * Side
        if MateForBot > 0 then
            Configuration["ShadowMate Status"] = "engine reports forced mate for side to move · M"..tostring(math.abs(tonumber(EngineResult.Mate)))
        elseif MateForBot < 0 then
            Configuration["ShadowMate Status"] = "forced mate threat against side to move · defense search active"
        else
            Configuration["ShadowMate Status"] = "mate telemetry reports neutral result"
        end
    else
        Configuration["ShadowMate Status"] = "board tracked · no immediate mate or one-move mate threat"
    end
    return {Move=nil, Kind="track", Reason=Configuration["ShadowMate Status"]}
end

SecondaryEngine.FindImmediateMateDefenseMove = FindImmediateMateDefenseMove
SecondaryEngine.RunTacticalScout = RunTacticalScout
SecondaryEngine.RunOpponentReader = RunOpponentReader
SecondaryEngine.RunDefenseGuard = RunDefenseGuard
SecondaryEngine.RunEndgameDrawHunter = RunEndgameDrawHunter
SecondaryEngine.RunHintEngine = RunHintEngine
SecondaryEngine.RunAssistantEngineSuite = RunAssistantEngineSuite
SecondaryEngine.RunShadowMateCore = RunShadowMateCore

-- FIDE repetition identity ignores the en-passant target unless a legal EP
-- capture is actually available. This avoids false repetition matches from a
-- merely advertised FEN target when the pawn is pinned or absent.
PositionKey = function(Fen)
    local Fields = {}
    for Field in string.gmatch(Fen or "", "%S+") do
        table.insert(Fields, Field)
    end
    if #Fields < 4 then return nil end

    local EffectiveEnPassant = "-"
    if Fields[4] ~= "-" then
        local State = ParsePositionFen(Fen)
        if State then
            for From = 0, 63 do
                local To = SquareToIndex(Fields[4])
                if To and IsEnPassantCapture(State, From, To) then
                    local Uci = IndexToSquare(From) .. Fields[4]
                    local NextFen = ApplyUciToFen(Fen, Uci)
                    local NextState = NextFen and ParsePositionFen(NextFen)
                    if NextState and not IsInCheck(NextState, State.Turn) then
                        EffectiveEnPassant = Fields[4]
                        break
                    end
                end
            end
        end
    end

    return table.concat({Fields[1], Fields[2], Fields[3], EffectiveEnPassant}, " ")
end

local function CountLegalMoves(Fen, State)
    State = State or ParsePositionFen(Fen)
    if not State then
        return 0
    end

    local Color = State.Turn
    local Enemy = Color == "w" and "b" or "w"
    local Count = 0

    local function Try(From, To, Promotion)
        local TargetPiece = State.Board[To]
        if TargetPiece ~= "." then
            local TargetIsWhite = TargetPiece == TargetPiece:upper()
            if (Color == "w" and TargetIsWhite) or (Color == "b" and not TargetIsWhite)
            or TargetPiece:lower() == "k" then
                return false
            end
        end

        local Uci = IndexToSquare(From) .. IndexToSquare(To) .. (Promotion or "")
        local NextFen = ApplyUciToFen(Fen, Uci)
        local NextState = NextFen and ParsePositionFen(NextFen)
        if NextState and not IsInCheck(NextState, Color) then
            Count = Count + 1
            return true
        end
        return false
    end

    for From = 0, 63 do
        local Piece = State.Board[From]
        if Piece and Piece ~= "." then
            local IsWhite = Piece == Piece:upper()
            local OwnPiece = (Color == "w" and IsWhite) or (Color == "b" and not IsWhite)
            if OwnPiece then
                local Kind = Piece:lower()
                local Row = math.floor(From / 8)
                local File = From % 8

                if Kind == "p" then
                    local Direction = Color == "w" and -1 or 1
                    local StartRow = Color == "w" and 6 or 1
                    local NextRow = Row + Direction
                    if NextRow >= 0 and NextRow < 8 then
                        local Forward = NextRow * 8 + File
                        if State.Board[Forward] == "." then
                            local Promotion = (NextRow == 0 or NextRow == 7) and "q" or nil
                            Try(From, Forward, Promotion)
                            local DoubleRow = Row + 2 * Direction
                            if Row == StartRow and State.Board[DoubleRow * 8 + File] == "." then
                                Try(From, DoubleRow * 8 + File, nil)
                            end
                        end

                        for _, FileStep in ipairs({-1, 1}) do
                            local CaptureFile = File + FileStep
                            if CaptureFile >= 0 and CaptureFile < 8 then
                                local To = NextRow * 8 + CaptureFile
                                local Target = State.Board[To]
                                local IsEnemy = Target ~= "."
                                    and ((Color == "w" and Target == Target:lower())
                                    or (Color == "b" and Target == Target:upper()))
                                local IsEp = IsEnPassantCapture(State, From, To)
                                if IsEnemy or IsEp then
                                    local Promotion = (NextRow == 0 or NextRow == 7) and "q" or nil
                                    Try(From, To, Promotion)
                                end
                            end
                        end
                    end
                elseif Kind == "n" then
                    local Offsets = {{-2,-1},{-2,1},{-1,-2},{-1,2},{1,-2},{1,2},{2,-1},{2,1}}
                    for _, Offset in ipairs(Offsets) do
                        local R, F = Row + Offset[1], File + Offset[2]
                        if R >= 0 and R < 8 and F >= 0 and F < 8 then
                            Try(From, R * 8 + F, nil)
                        end
                    end
                elseif Kind == "b" or Kind == "r" or Kind == "q" then
                    local Directions = {}
                    if Kind == "b" or Kind == "q" then
                        table.insert(Directions, {-1,-1})
                        table.insert(Directions, {-1,1})
                        table.insert(Directions, {1,-1})
                        table.insert(Directions, {1,1})
                    end
                    if Kind == "r" or Kind == "q" then
                        table.insert(Directions, {-1,0})
                        table.insert(Directions, {1,0})
                        table.insert(Directions, {0,-1})
                        table.insert(Directions, {0,1})
                    end
                    for _, Direction in ipairs(Directions) do
                        local R, F = Row + Direction[1], File + Direction[2]
                        while R >= 0 and R < 8 and F >= 0 and F < 8 do
                            local To = R * 8 + F
                            local Target = State.Board[To]
                            if Target == "." then
                                Try(From, To, nil)
                            else
                                local TargetIsWhite = Target == Target:upper()
                                local IsEnemy = (Color == "w" and not TargetIsWhite)
                                    or (Color == "b" and TargetIsWhite)
                                if IsEnemy then Try(From, To, nil) end
                                break
                            end
                            R = R + Direction[1]
                            F = F + Direction[2]
                        end
                    end
                elseif Kind == "k" then
                    for RowStep = -1, 1 do
                        for FileStep = -1, 1 do
                            if RowStep ~= 0 or FileStep ~= 0 then
                                local R, F = Row + RowStep, File + FileStep
                                if R >= 0 and R < 8 and F >= 0 and F < 8 then
                                    Try(From, R * 8 + F, nil)
                                end
                            end
                        end
                    end

                    local HomeRow = Color == "w" and 7 or 0
                    local HomeKing = HomeRow * 8 + 4
                    local KingSideRight = Color == "w" and "K" or "k"
                    local QueenSideRight = Color == "w" and "Q" or "q"
                    local Rook = Color == "w" and "R" or "r"
                    if From == HomeKing and not IsInCheck(State, Color) then
                        if State.Castling:find(KingSideRight, 1, true)
                        and State.Board[HomeRow * 8 + 5] == "."
                        and State.Board[HomeRow * 8 + 6] == "."
                        and State.Board[HomeRow * 8 + 7] == Rook
                        and not IsSquareAttacked(State, HomeRow * 8 + 5, Enemy)
                        and not IsSquareAttacked(State, HomeRow * 8 + 6, Enemy) then
                            Try(From, HomeRow * 8 + 6, nil)
                        end
                        if State.Castling:find(QueenSideRight, 1, true)
                        and State.Board[HomeRow * 8 + 1] == "."
                        and State.Board[HomeRow * 8 + 2] == "."
                        and State.Board[HomeRow * 8 + 3] == "."
                        and State.Board[HomeRow * 8] == Rook
                        and not IsSquareAttacked(State, HomeRow * 8 + 3, Enemy)
                        and not IsSquareAttacked(State, HomeRow * 8 + 2, Enemy) then
                            Try(From, HomeRow * 8 + 2, nil)
                        end
                    end
                end
            end
        end
    end

    return Count
end

local function HasAnyLegalMove(Fen, State)
    return CountLegalMoves(Fen, State) > 0
end

local function PvReachesStalemate(CurrentFen, PvText)
    if type(PvText) ~= "string" or PvText == "" then
        return false
    end
    local InitialTurn = CurrentFen:match("%s([wb])%s")
    if not InitialTurn then
        return false
    end
    local OpponentTurn = InitialTurn == "w" and "b" or "w"
    local ReplayFen = CurrentFen

    for Uci in string.gmatch(PvText, "%S+") do
        local NextFen = ApplyUciToFen(ReplayFen, Uci)
        local State = NextFen and ParsePositionFen(NextFen)
        if not State then
            return false
        end
        ReplayFen = NextFen
        if State.Turn == OpponentTurn and not IsInCheck(State, OpponentTurn)
        and not HasAnyLegalMove(ReplayFen, State) then
            return true
        end
    end
    return false
end

local function FindMatchingLine(History, Lines)
    for _, Opening in ipairs(Lines) do
        local Matches = true
        for Index, Move in ipairs(History) do
            if Opening.Moves[Index] ~= Move then
                Matches = false
                break
            end
        end

        local NextMove = Opening.Moves[#History + 1]
        if Matches and NextMove then
            return NextMove, OpeningMetadata.Label(Opening.Name)
        end
    end

    return nil
end

local function FindRandomMatchingLine(History, Lines)
    local Matches = {}
    for _, Opening in ipairs(Lines) do
        local IsMatch = true
        for Index, Move in ipairs(History) do
            if Opening.Moves[Index] ~= Move then
                IsMatch = false
                break
            end
        end
        local NextMove = Opening.Moves[#History + 1]
        if IsMatch and NextMove then
            table.insert(Matches, {Move = NextMove, Name = OpeningMetadata.Label(Opening.Name)})
        end
    end
    if #Matches == 0 then return nil end
    local Selected = Matches[math.random(1, #Matches)]
    return Selected.Move, Selected.Name
end

function OpeningMetadata.FindTransposedBookMove(CurrentFen, Lines)
    if type(CurrentFen) ~= "string" or type(Lines) ~= "table" then return nil end
    local TargetKey = PositionKey(CurrentFen)
    if not TargetKey then return nil end
    for _, Opening in ipairs(Lines) do
        local ReplayFen = STANDARD_START_FEN
        for _, RawMove in ipairs(Opening.Moves or {}) do
            if PositionKey(ReplayFen) == TargetKey then
                local Candidate = GetUCI(RawMove)
                if Candidate and SecondaryEngine.IsLegalMove(CurrentFen, Candidate) then
                    return Candidate, OpeningMetadata.Label(Opening.Name)
                end
                break
            end
            local Move = GetUCI(RawMove)
            if not Move or not SecondaryEngine.IsLegalMove(ReplayFen, Move) then break end
            ReplayFen = ApplyUciToFen(ReplayFen, Move)
            if not ReplayFen then break end
        end
    end
    return nil
end

local function FindBookMove(Ucis, CurrentFen)
    -- Session.ucis is game-owned data. Treat malformed or unexpected entries as
    -- an unavailable book position rather than allowing the book reader to stop
    -- the main analysis loop with an indexing/iteration error.
    if type(Ucis) ~= "table" then
        return nil
    end

    local History = {}
    local HistoryOk = pcall(function()
        for _, Entry in ipairs(Ucis) do
            local Move = GetUCI(Entry)
            if not Move then
                error("unsupported move entry in session history")
            end
            History[#History + 1] = Move
        end
    end)
    if not HistoryOk or #History >= 32 then
        return nil
    end

    -- Give the selected gambit priority over the general opening book.
    local SelectedGambit = Configuration["Selected Gambit"]
    local SelectedGambitLines = nil
    if SelectedGambit and SelectedGambit ~= "None" then
        local GambitProfile = GambitProfiles[SelectedGambit]
        SelectedGambitLines = GambitProfile
            and GambitProfile[Configuration["Gambit Plan"]]
        if SelectedGambitLines then
            local Matcher = SelectedGambit == "Gambit Mix"
                and FindRandomMatchingLine or FindMatchingLine
            local MatchOk, GambitMove, GambitName = pcall(Matcher, History, SelectedGambitLines)
            if MatchOk and GambitMove
                and (not CurrentFen or (SecondaryEngine.IsLegalMove(CurrentFen, GambitMove)
                    and ApplyUciToFen(CurrentFen, GambitMove))) then
                return GambitMove, GambitName
            end
        end
    end

    local MatchOk, OpeningMove, OpeningName = pcall(FindMatchingLine, History, OpeningLines)
    if MatchOk and OpeningMove
        and (not CurrentFen or (SecondaryEngine.IsLegalMove(CurrentFen, OpeningMove)
            and ApplyUciToFen(CurrentFen, OpeningMove))) then
        return OpeningMove, OpeningMetadata.Label(OpeningName)
    end

    -- Match book positions reached by a different legal move order. The candidate
    -- is replayed against the live FEN and independently checked before use.
    if CurrentFen then
        if SelectedGambitLines then
            local TransposedGambit, TransposedGambitName = OpeningMetadata.FindTransposedBookMove(CurrentFen, SelectedGambitLines)
            if TransposedGambit then return TransposedGambit, TransposedGambitName end
        end
        local Transposed, TransposedName = OpeningMetadata.FindTransposedBookMove(CurrentFen, OpeningLines)
        if Transposed then return Transposed, TransposedName end
    end
    return nil
end

local function ExtractMoveInfo(Entry)
    local UCI, SAN
    local IsCapture, IsCheck, IsPromotion = false, false, false

    if type(Entry) == "table" then
        UCI = GetUCI(Entry)
        SAN = tostring(Entry.san or Entry.SAN or Entry.notation or "")
        IsCapture = Entry.isCapture == true or Entry.capture == true
        IsCheck = Entry.isCheck == true or Entry.check == true
        IsPromotion = Entry.promotion ~= nil and Entry.promotion ~= false
    elseif type(Entry) == "string" then
        UCI = GetUCI(Entry)
        SAN = Entry
    end

    if SAN:find("x", 1, true) then
        IsCapture = true
    end
    if SAN:find("+", 1, true) or SAN:find("#", 1, true) then
        IsCheck = true
    end
    if UCI and #UCI == 5 then
        IsPromotion = true
    end

    return UCI, SAN, IsCapture, IsCheck, IsPromotion
end

local function ClassifyOpponent(Session, Fen)
    if not Session or type(Session.ucis) ~= "table" then
        return "Unknown", "Move history unavailable."
    end

    local History = Session.ucis
    local SideToMove = Fen:match("%s([wb])%s")
    if not SideToMove then
        return "Unknown", "Could not read the current position."
    end

    -- At the player's turn, the most recent move belongs to the opponent.
    local OpponentColor = SideToMove == "w" and "b" or "w"
    local Count = 0
    local AggressiveScore = 0
    local TacticalScore = 0
    local MetadataCount = 0

    for Index = #History, 1, -2 do
        if Count >= 10 then
            break
        end

        local Entry = History[Index]
        local UCI, SAN, IsCapture, IsCheck, IsPromotion = ExtractMoveInfo(Entry)

        if UCI or SAN ~= "" then
            Count = Count + 1

            if IsCapture then
                TacticalScore = TacticalScore + 1.5
                MetadataCount = MetadataCount + 1
            end
            if IsCheck then
                TacticalScore = TacticalScore + 2
                MetadataCount = MetadataCount + 1
            end
            if IsPromotion then
                TacticalScore = TacticalScore + 2
                MetadataCount = MetadataCount + 1
            end

            if UCI then
                local FromRank = tonumber(UCI:sub(2, 2))
                local ToFile = UCI:sub(3, 3)
                local ToRank = tonumber(UCI:sub(4, 4))

                if FromRank and ToRank then
                    local Advances =
                        (OpponentColor == "w" and ToRank > FromRank)
                        or (OpponentColor == "b" and ToRank < FromRank)

                    if Advances then
                        AggressiveScore = AggressiveScore + 1
                    end

                    if ToFile == "c" or ToFile == "d"
                    or ToFile == "e" or ToFile == "f" then
                        AggressiveScore = AggressiveScore + 0.35
                    end
                end
            end
        end
    end

    if Count < 4 then
        return "Unknown", "Need at least 4 opponent moves."
    end

    if TacticalScore >= 2 and MetadataCount > 0 then
        return "Tactical", "Prioritize king safety and calculate forcing moves."
    end

    if AggressiveScore >= Count * 0.9 then
        return "Aggressive", "Prioritize development, central control and solid defense."
    end

    if Count >= 6 then
        return "Balanced", "Contest the center and improve piece activity."
    end

    return "Unknown", "Not enough reliable style signals yet."
end

local function GetOpponentQualityBand(Stats)
    Stats = Stats or Configuration["Opponent Model Stats"] or {}
    local Samples = tonumber(Stats.Samples) or 0
    if Samples < 3 then
        return "Learning", "need 3+ evaluated moves"
    end

    local AverageLoss = tonumber(Stats.AverageLoss) or 0
    if AverageLoss <= 0.20 then
        return "Very precise", "usually keeps the engine evaluation"
    elseif AverageLoss <= 0.45 then
        return "Solid", "usually finds reasonable replies"
    elseif AverageLoss <= 0.85 then
        return "Inconsistent", "sometimes gives up evaluation"
    end
    return "Error-prone", "recent moves often lose evaluation"
end

local function UpdateOpponentProfile(Session, Fen)
    local Style, Advice = ClassifyOpponent(Session, Fen)
    Configuration["Opponent Style"] = Style
    Configuration["Opponent Advice"] = Advice

    if not Configuration["Opponent Modeling"] then
        ProfileLabel.Text = "Opponent: " .. Style .. "\nOpponent model paused\nNo evaluation grades or reply forecasts"
        return
    end

    local Stats = Configuration["Opponent Model Stats"] or {}
    local Band, BandAdvice = GetOpponentQualityBand(Stats)
    local Samples = tonumber(Stats.Samples) or 0
    local AverageLoss = tonumber(Stats.AverageLoss)
    local QualityLine = Samples > 0 and string.format(
        "Eval loss: %.2f | last: %s | moves: %d",
        AverageLoss or 0, tostring(Stats.LastGrade or Band), Samples
    ) or "Eval quality: collecting first sample"

    local Forecast = Configuration["Opponent Forecast"] or "Waiting for an analyzed line."
    local Confidence = Configuration["Opponent Forecast Confidence"] or "not available"
    local RepetitionLine = Configuration["Repetition Status"] or "repetition: not checked"
    ProfileLabel.Text = "Opponent: " .. Style .. " | " .. Band
        .. "\n" .. Advice
        .. "\n" .. QualityLine
        .. "\nForecast: " .. Forecast .. " [" .. Confidence .. "]"
        .. "\n" .. RepetitionLine
end

local function RecordOpponentMoveQuality(Result, Fen)
    if not Configuration["Opponent Modeling"] then
        return
    end

    local Baseline = Configuration["Opponent Eval Baseline"]
    local CurrentEval = Result and tonumber(Result.Evaluation)
    if type(Baseline) ~= "table" or Baseline.Processed
    or CurrentEval == nil or Result.Mate ~= nil
    or tonumber(Baseline.Evaluation) == nil then
        return
    end

    local SideToMove = Fen and Fen:match("%s([wb])%s")
    if not SideToMove then
        return
    end
    local OpponentColor = SideToMove == "w" and "b" or "w"
    if Baseline.OpponentColor ~= OpponentColor then
        return
    end

    -- Stockfish's standard evaluation is treated as White-centric, matching the
    -- sign convention already used by IsBadlyLosing() and the Cloud Eval parser.
    -- Positive gain means the opponent improved their position; negative means
    -- they let evaluation slip compared with the prior engine baseline.
    local OpponentSign = OpponentColor == "w" and 1 or -1
    local OpponentGain = (CurrentEval - Baseline.Evaluation) * OpponentSign
    local EvalLoss = -OpponentGain
    local Grade, QualityValue
    if EvalLoss <= 0.12 then
        Grade, QualityValue = "Best-like", 1.00
    elseif EvalLoss <= 0.35 then
        Grade, QualityValue = "Good", 0.82
    elseif EvalLoss <= 0.75 then
        Grade, QualityValue = "Inaccuracy", 0.55
    elseif EvalLoss <= 1.50 then
        Grade, QualityValue = "Mistake", 0.25
    else
        Grade, QualityValue = "Blunder", 0.00
    end

    local Stats = Configuration["Opponent Model Stats"]
    Stats.Samples = (tonumber(Stats.Samples) or 0) + 1
    Stats.LastLoss = EvalLoss
    Stats.LastGrade = Grade
    Stats.AverageLoss = ((tonumber(Stats.AverageLoss) or 0)
        * (Stats.Samples - 1) + math.max(0, EvalLoss)) / Stats.Samples
    local PriorQuality = tonumber(Stats.Quality) or 0.5
    Stats.Quality = PriorQuality * 0.65 + QualityValue * 0.35

    if Grade == "Best-like" then
        Stats.BestLike = (Stats.BestLike or 0) + 1
    elseif Grade == "Good" then
        Stats.Good = (Stats.Good or 0) + 1
    elseif Grade == "Inaccuracy" then
        Stats.Inaccuracies = (Stats.Inaccuracies or 0) + 1
    elseif Grade == "Mistake" then
        Stats.Mistakes = (Stats.Mistakes or 0) + 1
    else
        Stats.Blunders = (Stats.Blunders or 0) + 1
    end

    Baseline.Processed = true
    Configuration["Opponent Eval Baseline"] = Baseline
    Configuration["Last Opponent Eval Swing"] = OpponentGain
end

local function CommitOpponentBaseline(Pending, ObservedFen)
    if type(Pending) ~= "table" or type(ObservedFen) ~= "string"
    or ObservedFen == Pending.Fen then
        return false
    end

    local ObservedTurn = ObservedFen:match("%s([wb])%s")
    if not ObservedTurn or ObservedTurn ~= Pending.OpponentColor then
        return false
    end

    local ExpectedFen = ApplyUciToFen(Pending.Fen, Pending.Uci)
    if not ExpectedFen or PositionKey(ExpectedFen) ~= PositionKey(ObservedFen) then
        Configuration["Opponent Eval Baseline"] = nil
        return false
    end

    if not Configuration["Opponent Modeling"]
    or tonumber(Pending.ExpectedAfterEval) == nil then
        return true
    end

    Configuration["Opponent Eval Baseline"] = {
        Evaluation = Pending.ExpectedAfterEval,
        Fen = ObservedFen,
        OpponentColor = Pending.OpponentColor,
        Processed = false,
    }
    return true
end

local function ResetOpponentModelState()
    Configuration["Opponent Eval Baseline"] = nil
    Configuration["Opponent Model Stats"] = {
        Samples = 0,
        AverageLoss = 0,
        Quality = 0.5,
        LastLoss = nil,
        LastGrade = "Not rated yet",
        BestLike = 0,
        Good = 0,
        Inaccuracies = 0,
        Mistakes = 0,
        Blunders = 0,
    }
    Configuration["Opponent Forecast"] = "Waiting for an analyzed line."
    Configuration["Opponent Forecast UCI"] = nil
    Configuration["Opponent Forecast Confidence"] = "not available"
end

--// Session + FEN safety checks ---------------------------------------------

local function IsMyTurn(Session)
    local Success, Result = pcall(function()
        return Session:isMyTurn()
    end)
    return Success and Result == true
end

local function GetFen(Session)
    local Success, Fen = pcall(function()
        return Session.engine:getFen()
    end)
    if Success and type(Fen) == "string" then
        return Fen
    end
    return nil
end

local function IsPositionCurrent(Session, Fen)
    if Closed or not Gui.Parent then
        return false
    end
    if App.session ~= Session then
        return false
    end
    if Session.kind ~= "online" or Session.over then
        return false
    end
    if not IsMyTurn(Session) then
        return false
    end
    return GetFen(Session) == Fen
end

local function InvalidateAnalysis(ForceEngine)
    SavePersistentSettings()
    Configuration["Request Token"] = Configuration["Request Token"] + 1
    Configuration["Auto Play Token"] = Configuration["Auto Play Token"] + 1
    CancelScheduledAutoPlay()
    Configuration.Thinking = false
    Configuration["Last FEN"] = nil
    Configuration["Pending Move"] = nil
    Configuration["Prediction Cache Generation"] = (tonumber(Configuration["Prediction Cache Generation"]) or 0) + 1
    Configuration["Predictive Reply Cache"] = nil
    Configuration["Prediction Cache Status"] = Configuration["Predictive Premoves"] == true
        and "settings changed · awaiting fresh analysis" or "disabled"
    if PredictionStatusLabel then PredictionStatusLabel.Text = Configuration["Prediction Cache Status"] end
    Configuration["Next Request"] = 0
    Configuration["Force Engine"] = ForceEngine == true
    Configuration.Clear_Arrow()
end

Configuration.InvalidateAnalysis = InvalidateAnalysis
Configuration.SetEngineMode = function(Mode)
    local Allowed = {Stockfish=true, Local=true, ["LuaEng+"]=true, Auto=true}
    if not Allowed[Mode] then return false end
    Configuration["Engine Mode"] = Mode
    Configuration["Engine Selector Enabled"] = Mode == "Auto"
    Configuration["Use Second Engine"] = false
    Configuration["Engine Selector Status"] = "mode selected · " .. Mode
    UpdateSecondEngineButton()
    InvalidateAnalysis(true)
    EngineLabel.Text = "ENGINE MODE: " .. Mode
        .. (Mode == "Auto" and "\nAdaptive Stockfish / Local / LuaEng+ selection and recovery." or "\nExplicit engine only; no silent fallback.")
    return true
end

Configuration.SetGambitPlan = function(Value)
    if Value ~= "Adaptive" and Value ~= "Sharp" then return false end
    if Configuration["Gambit Plan"] == Value then return true end
    Configuration["Gambit Plan"] = Value
    InvalidateAnalysis(false)
    EngineLabel.Text = "Gambit plan: " .. Value .. "\nApplies to the selected gambit."
    return true
end

Configuration.SetSSBEnabled = function(Enabled)
    Configuration["SSB Enabled"] = Enabled == true
    Configuration["SSB Last Status"] = Configuration["SSB Enabled"] and "enabled · awaiting candidates" or "disabled by user"
    UpdateSSBButton()
    InvalidateAnalysis(false)
    EngineLabel.Text = Configuration["SSB Enabled"]
        and "SSB ENABLED\nStrategic ranking is followed by deeper verification."
        or "SSB DISABLED\nOriginal RC6 engine selection remains active."
end

Configuration.SetSSBMaxLoss = function(Value)
    Configuration["SSB Max Loss"] = math.clamp(tonumber(Value) or 0.18, 0.05, 0.35)
    InvalidateAnalysis(false)
    EngineLabel.Text = string.format("SSB maximum candidate loss: %.2f pawns", Configuration["SSB Max Loss"])
end

--// Second-engine analysis -----------------------------------------------------
-- Scores from RoBot are in pawns from the side-to-move perspective. Search
-- budgets are device-aware; Stockfish remains the primary online engine.
local function GetSecondEngineLimits(DepthOverride, NodeLimitOverride, TimeLimitOverride)
    local IsTouch = UserInputService.TouchEnabled
    local StyleName = Configuration["Play Style"] or "Magnus"
    local Target = Configuration["Active Performance Target"]
        or Configuration["Performance Target"] or "90-94"
    -- Local-mode defaults remain conservative; LuaEng+ has its own deeper
    -- depth-20 budget path below.
    local BulletMode = Configuration["LuaEng+ Bullet Mode"] == true
        and Configuration["Engine Mode"] == "LuaEng+"
    local Depth = IsTouch and 9 or 10
    local NodeLimit = IsTouch and 420000 or 640000
    local TimeLimitMs = IsTouch and 1800 or 2300

    if not BulletMode and (Target == "96-98" or Target == "98-100") then
        Depth = IsTouch and 9 or 10
        NodeLimit = IsTouch and 520000 or 800000
        TimeLimitMs = IsTouch and 2000 or 2500
    end
    if StyleName == "1 Elo" then
        Depth = 2
        NodeLimit = IsTouch and 6000 or 9000
        TimeLimitMs = IsTouch and 120 or 160
    elseif StyleName == "700 Elo" then
        Depth = math.min(Depth, 3)
        NodeLimit = math.min(NodeLimit, IsTouch and 9000 or 16000)
    elseif StyleName == "1205 Elo" or StyleName == "1350 Elo" then
        Depth = math.min(Depth, 3)
        NodeLimit = math.min(NodeLimit, IsTouch and 11000 or 22000)
    end
    if BulletMode then
        Depth = IsTouch and 8 or 9
        NodeLimit = IsTouch and 18000 or 28000
        TimeLimitMs = IsTouch and 75 or 105
    end

    if type(DepthOverride) == "number" then Depth = DepthOverride end
    if type(NodeLimitOverride) == "number" then NodeLimit = NodeLimitOverride end
    if type(TimeLimitOverride) == "number" then TimeLimitMs = TimeLimitOverride end

    return math.clamp(math.floor(Depth), 1, 10),
        math.clamp(math.floor(NodeLimit), 1000, 800000),
        math.clamp(math.floor(TimeLimitMs), 40, 3000)
end

-- Cache only successfully required native modules. Modules that are absent at
-- startup are checked again later in case the game loads them after this script.
local NativeBotModuleCache = {}
local function GetNativeBotModule(ModuleName)
    if NativeBotModuleCache[ModuleName] then
        return NativeBotModuleCache[ModuleName]
    end
    local Ok, Module = pcall(function()
        local Replicated = game:GetService("ReplicatedStorage")
        local ChessFolder = Replicated:FindFirstChild("Chess")
        local Candidate = ChessFolder and ChessFolder:FindFirstChild(ModuleName)
        if not Candidate or not Candidate:IsA("ModuleScript") then return nil end
        return require(Candidate)
    end)
    if Ok and type(Module) == "table" and type(Module.think) == "function" then
        NativeBotModuleCache[ModuleName] = Module
        return Module
    end
    return nil
end

local function GetNativeBotRating()
    local Target = Configuration["Active Performance Target"]
        or Configuration["Performance Target"] or "90-94"
    if Target == "96-98" or Target == "98-100" then return 3000 end

    -- Keep Move Assist's native strength parameter aligned with its existing
    -- play-style selector instead of overriding the user's selected style.
    local RatingByStyle = {
        ["1 Elo"] = 1000,
        ["700 Elo"] = 1100,
        ["1205 Elo"] = 1400,
        ["1350 Elo"] = 1700,
        ["Levy"] = 2400,
        ["Magnus"] = 3000,
        ["Hikaru"] = 3000,
        ["Hans Niemann"] = 2900,
    }
    return RatingByStyle[Configuration["Play Style"] or "Magnus"] or 2800
end

local function GetNativeBotCandidate(Fen, Depth, TimeLimitMs, CollectAll)
    -- Query the game-native providers. LuaEng+ can compare both outputs; Local
    -- mode keeps its original first-success behavior. Each candidate is checked
    -- against the independent tactical search before it can be selected.
    local Searchers = {
        {Name = "VortexBot", Module = GetNativeBotModule("VortexBot")},
        {Name = "Chess.Bot", Module = GetNativeBotModule("Bot")},
    }
    local LastError = "game native bot modules unavailable"
    local Candidates = {}
    local SeenMoves = {}
    for _, Entry in ipairs(Searchers) do
        local Native = Entry.Module
        if Native then
            local NativeDepth = 20
            local RequestedBudgetMs = Configuration["LuaEng+ Bullet Mode"] == true
                and (tonumber(Configuration["LuaEng+ Native Time Ms"]) or 400)
                or (tonumber(TimeLimitMs) or 220)
            local BulletBudgetMs = math.clamp(RequestedBudgetMs, 100, 1000)
            local NativeTime = math.clamp(BulletBudgetMs / 1000, 0.10, 1.00)
            local NativeRating = GetNativeBotRating()
            local Options = {
                rating = NativeRating,
                depth = 20,
                time = NativeTime,
                noise = 0,
                blunder = 0,
            }
            local Ok, MoveResult, Info = pcall(function()
                return Native.think(Fen, {}, Options, {})
            end)
            if Ok then
                local Move = GetUCI(MoveResult)
                local FullyLegal = Move
                    and type(SecondaryEngine.IsLegalMove) == "function"
                    and SecondaryEngine.IsLegalMove(Fen, Move)
                local ChildFen = FullyLegal and ApplyUciToFen(Fen, Move) or nil
                if FullyLegal and ChildFen then
                    if not SeenMoves[Move] then
                        SeenMoves[Move] = true
                        Candidates[#Candidates + 1] = {
                            Move = Move,
                            Source = Entry.Name,
                            Info = type(Info) == "table" and Info or {},
                            RequestedDepth = NativeDepth,
                            ReportedDepth = type(Info) == "table" and tonumber(
                                Info.depth or Info.Depth or Info.completedDepth or Info.completed_depth
                            ) or nil,
                            TimeBudgetMs = NativeTime * 1000,
                        }
                        if not CollectAll or Configuration["LuaEng+ Bullet Mode"] == true then break end
                    end
                else
                    LastError = Entry.Name .. " returned no fully legal move"
                end
            else
                LastError = Entry.Name .. " error: " .. string.sub(tostring(MoveResult), 1, 100)
            end
        end
    end
    if #Candidates == 0 then return nil, LastError end
    return {
        Move = Candidates[1].Move,
        Source = Candidates[1].Source,
        Info = Candidates[1].Info,
        TimeBudgetMs = Candidates[1].TimeBudgetMs,
        Candidates = Candidates,
    }
end

local function BuildSecondaryHistoryFens(Session, CurrentFen)
    local Moves=Session and Session.ucis
    if type(Moves)~="table" then return nil end
    local ReplayFen=STANDARD_START_FEN
    local HistoryFens={}
    for _,Entry in ipairs(Moves) do
        HistoryFens[#HistoryFens+1]=ReplayFen
        local Uci=GetUCI(Entry)
        local NextFen=Uci and ApplyUciToFen(ReplayFen,Uci)
        if not NextFen then return nil end
        ReplayFen=NextFen
    end
    if PositionKey(ReplayFen)~=PositionKey(CurrentFen) then return nil end
    return HistoryFens
end

local function RunSecondEngine(Fen, DepthOverride, NodeLimitOverride, TimeLimitOverride, SkipNative, Session, IncludeCurrentInHistory, HistoryParentFen)
    -- Explicit Local mode must be allowed to call the embedded RC6 engine even
    -- when the adaptive selector is disabled. The selector flag gates only Auto;
    -- it must never disable a user-selected Local engine.
    if not Configuration["Use Second Engine"]
    and Configuration["Engine Selector Enabled"] ~= true
    and Configuration["Auto Play Driver"] ~= "RoBot"
    and Configuration["Engine Mode"] ~= "Local" then
        return nil, "disabled"
    end
    if type(SecondaryEngine) ~= "table" or type(SecondaryEngine.Analyze) ~= "function" then
        Configuration["Second Engine Status"] = "local engine unavailable"
        return nil, "local engine unavailable"
    end

    local InstantMateMove, InstantMateName = FindImmediateMateMove(Fen)
    if InstantMateMove then
        local RootTurn = Fen:match("%s([wb])%s")
        return {
            Move=InstantMateMove, ScorePawns=50, Depth=1, Nodes=0, TimeMs=0,
            PV={InstantMateMove}, Stopped=false, Mate=RootTurn == "w" and 1 or -1,
            MatingPattern=InstantMateName, IsCheckmate=false,
        }
    end

    local Depth, NodeLimit, TimeLimitMs = GetSecondEngineLimits(
        DepthOverride, NodeLimitOverride, TimeLimitOverride
    )
    local SearchStartedAt = os.clock()
    local HasNative = not SkipNative and (GetNativeBotModule("VortexBot") ~= nil
        or GetNativeBotModule("Bot") ~= nil)
    local LocalTimeLimitMs = HasNative
        and math.max(25, math.floor(TimeLimitMs * 0.85)) or TimeLimitMs
    local LocalNodeLimit = HasNative
        and math.max(1000, math.floor(NodeLimit * 0.90)) or NodeLimit

    local HistoryBaseFen = IncludeCurrentInHistory and HistoryParentFen or Fen
    local LocalHistoryFens = BuildSecondaryHistoryFens(Session, HistoryBaseFen)
    if IncludeCurrentInHistory and type(LocalHistoryFens) == "table" then
        LocalHistoryFens = table.clone(LocalHistoryFens)
        LocalHistoryFens[#LocalHistoryFens+1] = HistoryBaseFen
    end
    local Ok, Data = pcall(function()
        return SecondaryEngine.Analyze(Fen, {
            Depth = Depth,
            NodeLimit = LocalNodeLimit,
            TimeLimitMs = LocalTimeLimitMs,
            HistoryFens = LocalHistoryFens,
        })
    end)
    if not Ok or type(Data) ~= "table" then
        Configuration["Second Engine Status"] = "analysis error"
        Configuration["RoBot Status"] = "alpha-beta analysis error"
        return nil, tostring(Data)
    end

    local LocalMove = GetUCI(Data.BestMove)
    if not LocalMove
    or not ApplyUciToFen(Fen, LocalMove)
    or (type(SecondaryEngine.IsLegalMove) == "function"
        and not SecondaryEngine.IsLegalMove(Fen, LocalMove)) then
        Configuration["Second Engine Status"] = "no usable fully legal local move"
        return nil, "no usable local move"
    end

    local SelectedMove = LocalMove
    local SelectedPV = type(Data.PV) == "table" and table.clone(Data.PV) or {LocalMove}
    local SelectedScore = tonumber(Data.ScorePawns)
    local NativeCandidate, NativeError
    if not SkipNative then
        NativeCandidate, NativeError = GetNativeBotCandidate(Fen, Depth, TimeLimitMs)
    else
        NativeError = "native search skipped for reply-only audit"
    end
    local NativeAuditScore = nil
    local NativeAccepted = false
    local NativeName = NativeCandidate and NativeCandidate.Source or nil

    if NativeCandidate then
        if NativeCandidate.Move == LocalMove then
            NativeAccepted = true
            Configuration["Native Engine Status"] = NativeName .. " agrees with RoBot alpha-beta"
        else
            -- A native move must survive an independent legal reply search. The
            -- returned score is negated because the child FEN belongs to the opponent.
            local NativeChildFen = ApplyUciToFen(Fen, NativeCandidate.Move)
            if NativeChildFen and type(SecondaryEngine.IsLegalMove) == "function"
            and SecondaryEngine.IsLegalMove(Fen, NativeCandidate.Move) then
                local AuditTimeMs = math.max(15, math.min(50, math.floor(TimeLimitMs * 0.12)))
                local AuditNodes = math.max(1000, math.min(6500, math.floor(NodeLimit * 0.13)))
                local NativeAuditHistory = type(LocalHistoryFens) == "table" and table.clone(LocalHistoryFens) or nil
                if NativeAuditHistory then NativeAuditHistory[#NativeAuditHistory+1] = Fen end
                local AuditOk, Audit = pcall(function()
                    return SecondaryEngine.Analyze(NativeChildFen, {
                        Depth = math.max(1, math.min(2, Depth - 1)),
                        NodeLimit = AuditNodes,
                        TimeLimitMs = AuditTimeMs,
                        HistoryFens = NativeAuditHistory,
                    })
                end)
                local AuditDepth = AuditOk and type(Audit) == "table"
                    and (tonumber(Audit.Depth) or 0) or 0
                local AuditTerminal = AuditOk and type(Audit) == "table"
                    and (Audit.IsCheckmate == true or Audit.IsDraw == true)
                if AuditOk and type(Audit) == "table"
                and tonumber(Audit.ScorePawns) ~= nil
                and (AuditDepth >= 1 or AuditTerminal)
                and SelectedScore ~= nil then
                    NativeAuditScore = -tonumber(Audit.ScorePawns)
                    -- Mate scores are side-independent White-perspective values.
                    -- A negative score for the root mover means the proposed native
                    -- move permits a forced mate for the opponent, so reject it.
                    local RootSideSign = Fen:match("%s([wb])%s") == "w" and 1 or -1
                    local NativeAllowsOpponentMate = tonumber(Audit.Mate)
                        and (tonumber(Audit.Mate) * RootSideSign) < 0
                    local AllowedLoss = (Configuration["Active Performance Target"] == "96-98"
                        or Configuration["Active Performance Target"] == "98-100") and 0.22 or 0.36
                    if not NativeAllowsOpponentMate and NativeAuditScore >= SelectedScore - AllowedLoss then
                        SelectedMove = NativeCandidate.Move
                        SelectedScore = NativeAuditScore
                        SelectedPV = {SelectedMove}
                        for _, ReplyMove in ipairs(Audit.PV or {}) do
                            table.insert(SelectedPV, ReplyMove)
                        end
                        NativeAccepted = true
                        Configuration["Native Engine Status"] = string.format(
                            "%s accepted · RoBot audit %+.2f pawns",
                            NativeName, NativeAuditScore
                        )
                    else
                        Configuration["Native Engine Status"] = string.format(
                            "%s rejected · audit loss %.2f pawns",
                            NativeName, SelectedScore - NativeAuditScore
                        )
                    end
                else
                    Configuration["Native Engine Status"] = NativeName .. " candidate not proven by reply audit"
                end
            else
                Configuration["Native Engine Status"] = NativeName .. " candidate failed legality check"
            end
        end
    elseif not SkipNative then
        Configuration["Native Engine Status"] = NativeError or "native modules unavailable; alpha-beta only"
    end

    if not SkipNative then
        if NativeAccepted and NativeName then
            Configuration["RoBot Status"] = NativeName .. " + RoBot alpha-beta validation"
        else
            Configuration["RoBot Status"] = "RoBot alpha-beta selected · native candidate not used"
        end
    end

    return {
        Move = SelectedMove,
        SearchMove = LocalMove,
        ScorePawns = SelectedScore,
        SearchScorePawns = tonumber(Data.ScorePawns),
        NativeEngine = NativeAccepted and NativeName or nil,
        NativeMove = NativeCandidate and NativeCandidate.Move or nil,
        NativeAuditScorePawns = NativeAuditScore,
        NativeAccepted = NativeAccepted,
        Depth = tonumber(Data.Depth) or Depth,
        Nodes = (tonumber(Data.Nodes) or 0),
        TimeMs = (os.clock() - SearchStartedAt) * 1000,
        PV = SelectedPV,
        Stopped = Data.Stopped == true,
        Mate = SelectedMove == LocalMove and tonumber(Data.Mate) or nil,
        MateDistancePlies = SelectedMove == LocalMove and tonumber(Data.MateDistancePlies) or nil,
        HasForcedMate = SelectedMove == LocalMove and Data.HasForcedMate == true or false,
        IsCheckmate = Data.IsCheckmate == true,
        ClaimAvailable = Data.ClaimAvailable == true,
        ClaimType = Data.ClaimType,
        ShouldClaimDraw = Data.ShouldClaimDraw == true,
        AutomaticDraw = Data.AutomaticDraw == true,
        DrawReason = Data.DrawReason,
    }
end

-- Position profile remains available for diagnostics and explicit Local notes.
-- Auto's actual selection order is deterministic: Stockfish, then Local on failed
-- JSON/provider validation, then LuaEng+ if Local is unavailable.
local function GetEngineSelectionProfile(Fen)
    local Placement = type(Fen) == "string" and Fen:match("^(%S+)") or nil
    if not Placement then
        return {Engine = "Stockfish", Reason = "FEN profile unavailable; prefer Stockfish"}
    end

    local PieceCount, Queens, Phase = 0, 0, 0
    local PhaseValue = {q = 4, r = 2, b = 1, n = 1}
    for Rank in string.gmatch(Placement, "[^/]+") do
        for Piece in string.gmatch(Rank, "[prnbqkPRNBQK]") do
            PieceCount = PieceCount + 1
            local Kind = string.lower(Piece)
            if Kind == "q" then Queens = Queens + 1 end
            Phase = Phase + (PhaseValue[Kind] or 0)
        end
    end

    local LegalCount = nil
    if type(SecondaryEngine.GetLegalMoves) == "function" then
        local Ok, Moves = pcall(SecondaryEngine.GetLegalMoves, Fen)
        if Ok and type(Moves) == "table" then
            LegalCount = #Moves
        end
    end

    -- A forced / low-mobility position is small enough for RoBot's bounded search.
    if LegalCount ~= nil and LegalCount <= 4 then
        return {
            Engine = "RoBot",
            Reason = string.format("forced position · %d legal moves", LegalCount),
            PieceCount = PieceCount, LegalMoves = LegalCount, Phase = Phase,
        }
    end

    -- Quiet, queenless endings are the local engine's preferred workload.
    if LegalCount ~= nil and PieceCount <= 14 and Queens == 0
    and Phase <= 10 and LegalCount <= 20 then
        return {
            Engine = "RoBot",
            Reason = string.format("simple endgame · %d pieces / %d legal moves", PieceCount, LegalCount),
            PieceCount = PieceCount, LegalMoves = LegalCount, Phase = Phase,
        }
    end

    return {
        Engine = "Stockfish",
        Reason = string.format("complex/open position · %d pieces / %s legal moves", PieceCount,
            LegalCount and tostring(LegalCount) or "unknown"),
        PieceCount = PieceCount, LegalMoves = LegalCount, Phase = Phase,
    }
end

local function BuildLocalEngineResult(Fen, LocalAnalysis, IsFallback, FallbackReason)
    if type(LocalAnalysis) ~= "table" or not LocalAnalysis.Move then return nil end
    local RootTurn = type(Fen) == "string" and Fen:match("%s([wb])%s") or nil
    local WhiteEval = (tonumber(LocalAnalysis.ScorePawns) or 0)
        * (RootTurn == "w" and 1 or -1)
    return {
        Move = LocalAnalysis.Move,
        Evaluation = WhiteEval,
        Mate = LocalAnalysis.Mate,
        MateDistancePlies = LocalAnalysis.MateDistancePlies,
        HasForcedMate = LocalAnalysis.HasForcedMate == true,
        MatingPattern = LocalAnalysis.MatingPattern,
        Continuation = table.concat(LocalAnalysis.PV or {}, " "),
        Depth = LocalAnalysis.Depth,
        ScorePawns = tonumber(LocalAnalysis.ScorePawns),
        EngineKind = "Local",
        LocalFallback = IsFallback == true,
        LocalSelected = IsFallback ~= true,
        LocalFallbackReason = FallbackReason,
    }
end

-- LuaEng+ asks the game's VortexBot / Chess.Bot modules for candidates first.
-- RoBot then performs the independent deep search, tactical rejection and rescue path.
Configuration.BuildLuaEngPlusResult = function(Fen, DepthOverride, TimeLimitOverride, Session)
    local InstantMateMove, InstantMateName = nil, nil
    if Configuration["LuaEng+ Bullet Mode"] ~= true then
        InstantMateMove, InstantMateName = FindImmediateMateMove(Fen)
    end
    if InstantMateMove then
        local RootTurn = Fen:match("%s([wb])%s")
        Configuration["Native Engine Status"] = "LuaEng+ tactical override · " .. tostring(InstantMateName)
        Configuration["LuaEng+ Depth Status"] = "verified immediate mate · depth search not required"
        if Configuration["LuaEng+ Depth Status Proxy"] then
            Configuration["LuaEng+ Depth Status Proxy"].Text = Configuration["LuaEng+ Depth Status"]
        end
        return {
            Move=InstantMateMove, Evaluation=RootTurn == "w" and 50 or -50,
            Mate=RootTurn == "w" and 1 or -1,
            Continuation=InstantMateMove, Depth=1, ScorePawns=50,
            EngineKind="LuaEng+", LuaEngPlusSelected=true, NativeEngine="LuaEng+ mate recognizer",
            LocalReplyVerified=true, MatingPattern=InstantMateName,
        }
    end

    local Depth, NodeLimit, TimeLimitMs = GetSecondEngineLimits(DepthOverride, nil, TimeLimitOverride)
    local IsTouch = UserInputService.TouchEnabled
    local IsBullet = Configuration["LuaEng+ Bullet Mode"] == true
    local RootPreferredDepth = math.clamp(
        math.floor(tonumber(Configuration["LuaEng+ Search Depth"]) or 15), 10, 20
    )
    local RootDepth = 20
    local RootNodes, RootTimeMs, RootCritical
    if IsBullet then
        -- Quiet positions stay on a tight clock. In-check positions receive a
        -- tactical reserve so the engine can search evasions instead of blindly
        -- returning the first legal move when the clock is already critical.
        local BudgetState = ParsePositionFen(Fen)
        RootCritical = BudgetState and IsInCheck(BudgetState, BudgetState.Turn) or false
        RootNodes = RootCritical and (IsTouch and 36000 or 48000)
            or (IsTouch and 20000 or 30000)
        RootTimeMs = RootCritical
            and (IsTouch and 135 or 155)
            or math.clamp(tonumber(Configuration["LuaEng+ Root Search Ms"]) or (IsTouch and 75 or 95),
                40, IsTouch and 80 or 100)
    else
        RootNodes = IsTouch and 1500000 or 2000000
        RootTimeMs = math.clamp(tonumber(Configuration["LuaEng+ Root Search Ms"]) or (IsTouch and 3000 or 3500),
            250, 6000)
    end
    -- The bundled distilled NNUE is a weak proxy-fit model and adds work at
    -- every leaf. Bullet mode uses the faster classical evaluator; NNUE remains
    -- available in non-bullet analysis where its extra cost is acceptable.
    local NNUEDesiredBlend = IsBullet and 0 or math.clamp(
        tonumber(Configuration["LuaEng+ NNUE Blend"]) or 0.05, 0, 0.35)
    local NNUEBlendOK, NNUEBlendValue = SecondaryEngine.SetNNUEBlend(NNUEDesiredBlend)
    local NNUEStatus = SecondaryEngine.GetNNUEStatus()
    Configuration["LuaEng+ NNUE Status"] = string.format(
        "%s · blend %.2f · %s",
        tostring(NNUEStatus.Mode), tonumber(NNUEStatus.Blend) or NNUEDesiredBlend,
        IsBullet and "classical bullet fast path · NNUE bypassed"
            or (NNUEBlendOK and "connected to RoBot search" or "blend setup failed")
    )
    RefreshNNUEStatus(NNUEStatus)
    local OtherHistoryFens = IsBullet and nil or BuildSecondaryHistoryFens(Session, Fen)

    -- RoBot iteratively deepens up to depth 20. The time/node budgets always win;
    -- preferred depth 15 is a target, never a reason to overrun a bullet clock.
    -- Bullet uses the classical evaluator to avoid per-leaf NNUE overhead.
    local RootAuditOk, RootAudit = pcall(function()
        return SecondaryEngine.Analyze(Fen, {
            Depth = RootDepth,
            NodeLimit = RootNodes,
            TimeLimitMs = RootTimeMs,
            HistoryFens = OtherHistoryFens,
            UsePersistentTT = true,
        })
    end)
    local LocalBaselineMove = RootAuditOk and type(RootAudit) == "table"
        and GetUCI(RootAudit.BestMove) or nil
    local LocalBaselineScore = RootAuditOk and type(RootAudit) == "table"
        and tonumber(RootAudit.ScorePawns) or nil
    local LocalBaselineMate = RootAuditOk and type(RootAudit) == "table"
        and tonumber(RootAudit.Mate) or nil
    local RootAuditDepth = RootAuditOk and type(RootAudit) == "table"
        and (tonumber(RootAudit.Depth) or 0) or 0
    local RootBaselineReliable = RootAuditDepth >= 1
    local RootTurn = Fen:match("%s([wb])%s")
    local RootSideSign = RootTurn == "w" and 1 or -1
    local LocalFoundForcedWin = RootBaselineReliable and LocalBaselineMate
        and (LocalBaselineMate * RootSideSign) > 0

    if IsBullet then
        -- Bullet path: run a dedicated immediate-mate safety layer before returning.
        -- It is dormant in ordinary positions and activates only when the selected
        -- move allows the opponent a verified mate in one. This spends extra time
        -- only when a fast move would otherwise lose immediately.
        local MateDefenseUsed = false
        -- The exhaustive mate-defense scan is reserved for genuinely critical
        -- cases. Running it after every ordinary move would defeat bullet mode.
        local NeedMateSafety = RootCritical or (RootAuditDepth > 0 and RootAuditDepth < 3)
            or (type(LocalBaselineScore) == "number" and LocalBaselineScore < -2.5)
        if NeedMateSafety and LocalBaselineMove
            and SecondaryEngine.IsLegalMove(Fen, LocalBaselineMove) then
            local DefenseCallOk, DefenseMove, DefenseReason, DefenseIsSafe = pcall(
                FindImmediateMateDefenseMove, Fen, LocalBaselineMove, Session, true
            )
            if DefenseCallOk and type(DefenseMove) == "string"
                and SecondaryEngine.IsLegalMove(Fen, DefenseMove) then
                if DefenseMove ~= LocalBaselineMove then
                    LocalBaselineMove = DefenseMove
                    MateDefenseUsed = true
                end
                if DefenseReason then
                    Configuration["Native Engine Status"] = "bullet tactical safety · " .. tostring(DefenseReason)
                end
            elseif not DefenseCallOk then
                Configuration["Native Engine Status"] = "bullet tactical safety scan error · " .. tostring(DefenseMove)
            elseif DefenseReason then
                Configuration["Native Engine Status"] = "bullet tactical safety · " .. tostring(DefenseReason)
            end
        end
        if not LocalBaselineMove or not SecondaryEngine.IsLegalMove(Fen, LocalBaselineMove) then
            local EmergencyMoves = SecondaryEngine.GetLegalMoves(Fen)
            LocalBaselineMove = type(EmergencyMoves) == "table" and GetUCI(EmergencyMoves[1]) or nil
        end
        if LocalBaselineMove and SecondaryEngine.IsLegalMove(Fen, LocalBaselineMove) then
            local BulletScore = tonumber(LocalBaselineScore) or 0
            Configuration["Native Engine Status"] = "bullet fast path · bounded RoBot search · native/candidate audits skipped"
            Configuration["LuaEng+ Depth Status"] = string.format(
                "bullet budget · preferred d%d / max d20 · completed d%d · %dk nodes / %dms",
                RootPreferredDepth, RootAuditDepth,
                math.floor((tonumber(type(RootAudit) == "table" and RootAudit.Nodes or 0) or 0)/1000), RootTimeMs)
            if Configuration["LuaEng+ Depth Status Proxy"] then
                Configuration["LuaEng+ Depth Status Proxy"].Text = Configuration["LuaEng+ Depth Status"]
            end
            return {
                Move=LocalBaselineMove,
                Evaluation=BulletScore * RootSideSign,
                ScorePawns=BulletScore,
                Mate=LocalBaselineMate,
                HasForcedMate=type(RootAudit) == "table" and RootAudit.HasForcedMate == true or false,
                Continuation=type(RootAudit) == "table" and type(RootAudit.PV) == "table"
                    and table.concat(RootAudit.PV, " ") or LocalBaselineMove,
                Depth=RootAuditDepth,
                EngineKind="LuaEng+", LuaEngPlusSelected=true,
                NativeEngine="RoBot time-boxed bullet search",
                RequestedDepth=RootDepth, PreferredDepth=RootPreferredDepth,
                MaximumDepth=RootDepth, AchievedDepth=RootAuditDepth,
                NNUEUsed=(not IsBullet) and NNUEStatus.Enabled == true,
                NNUEMode=IsBullet and "classical bullet fast path" or NNUEStatus.Mode,
                NNUEBlend=NNUEStatus.Blend, LocalReplyVerified=true, LocalBaselineAccepted=true,
                BulletBudgetMs=RootTimeMs, BulletNodeLimit=RootNodes,
                TacticalMateDefenseUsed=MateDefenseUsed,
                TacticalSafetyLayer="verified immediate-mate defense",
            }
        end
        return nil, "no legal move found by bullet search or emergency legal-move list"
    end

    local NativeBundle, NativeError = GetNativeBotCandidate(Fen, RootDepth, TimeLimitMs, true)
    if not NativeBundle or type(NativeBundle.Candidates) ~= "table" then
        Configuration["Native Engine Status"] = tostring(NativeError or "native engine unavailable")
        if LocalBaselineMove and RootBaselineReliable
            and SecondaryEngine.IsLegalMove(Fen, LocalBaselineMove) then
            Configuration["Native Engine Status"] = "native unavailable · RoBot verified rescue move"
            return {
                Move=LocalBaselineMove,
                Evaluation=LocalBaselineScore and LocalBaselineScore * RootSideSign or 0,
                ScorePawns=LocalBaselineScore,
                Mate=LocalBaselineMate,
                HasForcedMate=RootAudit.HasForcedMate == true,
                Continuation=table.concat(RootAudit.PV or {LocalBaselineMove}, " "),
                Depth=tonumber(RootAudit.Depth) or RootDepth,
                EngineKind="LuaEng+", LuaEngPlusSelected=true,
                NativeEngine="RoBot verified rescue",
                RequestedDepth=RootDepth, PreferredDepth=RootPreferredDepth,
                MaximumDepth=RootDepth, AchievedDepth=RootAuditDepth,
                NNUEUsed=NNUEStatus.Enabled == true, NNUEMode=NNUEStatus.Mode,
                NNUEBlend=NNUEStatus.Blend, LocalReplyVerified=true, LocalBaselineAccepted=true,
            }
        end
        return nil, NativeError or "native engine unavailable and no verified rescue move"
    end

    local ChosenNative = nil
    local ChosenNativeScore = -math.huge
    local ChosenNativeAudit = nil
    local RejectedImmediateMate = 0
    local NativeCandidates = NativeBundle.Candidates
    local CandidateAuditDepth = 5
    local CandidateNodeLimit = IsTouch and 24000 or 36000
    local CandidateTimeMs = IsTouch and 160 or 230
    local OtherReplyHistory = type(OtherHistoryFens) == "table" and table.clone(OtherHistoryFens) or nil
    if OtherReplyHistory then OtherReplyHistory[#OtherReplyHistory+1] = Fen end

    -- Score every available native provider move. If it matches the root search,
    -- reuse that completed result; otherwise search the resulting position from
    -- the opponent's point of view and negate it back to the mover's perspective.
    for _, Native in ipairs(NativeCandidates) do
        local NativeMove = GetUCI(Native.Move)
        if NativeMove and SecondaryEngine.IsLegalMove(Fen, NativeMove) then
            local CandidateScore = nil
            local CandidateAudit = nil
            if NativeMove == LocalBaselineMove and LocalBaselineScore ~= nil and RootBaselineReliable then
                CandidateScore = LocalBaselineScore
                CandidateAudit = RootAudit
            else
                local ChildFen = ApplyUciToFen(Fen, NativeMove)
                if ChildFen then
                    local ThreatCheckOk, OpponentMateMove = pcall(FindImmediateMateMove, ChildFen)
                    if ThreatCheckOk and OpponentMateMove then
                        -- Never accept a native candidate that permits an immediate
                        -- verified mate on the opponent's next move.
                        RejectedImmediateMate = RejectedImmediateMate + 1
                    else
                        local AuditOK, Audit = pcall(function()
                            return SecondaryEngine.Analyze(ChildFen, {
                                Depth = CandidateAuditDepth,
                                NodeLimit = CandidateNodeLimit,
                                TimeLimitMs = CandidateTimeMs,
                                HistoryFens = OtherReplyHistory,
                                UsePersistentTT = true,
                            })
                        end)
                        local AuditDepth = AuditOK and type(Audit) == "table"
                            and (tonumber(Audit.Depth) or 0) or 0
                        local AuditTerminal = AuditOK and type(Audit) == "table"
                            and (Audit.IsCheckmate == true or Audit.IsDraw == true)
                        if AuditOK and type(Audit) == "table"
                            and tonumber(Audit.ScorePawns) ~= nil
                            and (AuditDepth >= 1 or AuditTerminal) then
                            CandidateScore = -tonumber(Audit.ScorePawns)
                            CandidateAudit = Audit
                            local AllowsOpponentMate = tonumber(Audit.Mate)
                                and (tonumber(Audit.Mate) * RootSideSign) < 0
                            if AllowsOpponentMate then CandidateScore = -10000 end
                        end
                    end
                end
            end
            if CandidateScore ~= nil and CandidateScore > ChosenNativeScore then
                ChosenNativeScore = CandidateScore
                ChosenNative = Native
                ChosenNativeAudit = CandidateAudit
            end
        end
    end

    if not ChosenNative then
        if LocalBaselineMove and LocalBaselineScore ~= nil and RootBaselineReliable
            and SecondaryEngine.IsLegalMove(Fen, LocalBaselineMove) then
            Configuration["Native Engine Status"] = "native candidates unverified · RoBot verified rescue move"
            return {
                Move=LocalBaselineMove,
                Evaluation=LocalBaselineScore * RootSideSign,
                ScorePawns=LocalBaselineScore,
                Mate=LocalBaselineMate,
                HasForcedMate=RootAudit.HasForcedMate == true,
                Continuation=table.concat(RootAudit.PV or {LocalBaselineMove}, " "),
                Depth=tonumber(RootAudit.Depth) or RootDepth,
                EngineKind="LuaEng+", LuaEngPlusSelected=true,
                NativeEngine="RoBot verified rescue",
                RequestedDepth=RootDepth, PreferredDepth=RootPreferredDepth,
                MaximumDepth=RootDepth, AchievedDepth=RootAuditDepth,
                NNUEUsed=NNUEStatus.Enabled == true, NNUEMode=NNUEStatus.Mode,
                NNUEBlend=NNUEStatus.Blend, LocalReplyVerified=true, LocalBaselineAccepted=true,
            }
        end
        return nil, "native candidates failed independent reply verification"
            .. (RejectedImmediateMate > 0 and (" · rejected " .. tostring(RejectedImmediateMate) .. " immediate-mate blunder(s)") or "")
            .. "; root search did not reach a trustworthy depth"
    end

    local ChosenMove = ChosenNative.Move
    local ChosenScore = ChosenNativeScore
    local ChosenSource = ChosenNative.Source
    local LocalBaselineAccepted = false
    local LocalThreshold = (Configuration["Active Performance Target"] == "96-98"
        or Configuration["Active Performance Target"] == "98-100") and 0.10 or 0.14
    local NativeAllowsOpponentMate = false
    if ChosenNativeAudit and tonumber(ChosenNativeAudit.Mate) then
        NativeAllowsOpponentMate = (tonumber(ChosenNativeAudit.Mate) * RootSideSign) < 0
    end

    -- A verified forced win always outranks a non-mating native move. Otherwise
    -- LuaEng+ only keeps the game-native move when it is close to the stronger
    -- root search; the old 0.55-pawn tolerance let clearly inferior moves through.
    if LocalBaselineMove and LocalBaselineScore ~= nil and RootBaselineReliable
        and SecondaryEngine.IsLegalMove(Fen, LocalBaselineMove)
        and (NativeAllowsOpponentMate or LocalFoundForcedWin
            or ChosenScore < LocalBaselineScore - LocalThreshold) then
        ChosenMove = LocalBaselineMove
        ChosenScore = LocalBaselineScore
        ChosenSource = "RoBot tactical correction"
        LocalBaselineAccepted = true
    end

    local ChosenPV = {ChosenMove}
    if LocalBaselineAccepted then
        for _, Move in ipairs(RootAudit.PV or {}) do
            if type(Move) == "string" and Move ~= ChosenMove then
                table.insert(ChosenPV, Move)
            end
        end
        Configuration["Native Engine Status"] = "native move corrected · deeper RoBot search found a safer/better move"
    else
        for _, Move in ipairs((ChosenNativeAudit and ChosenNativeAudit.PV) or {}) do
            if type(Move) == "string" then table.insert(ChosenPV, Move) end
        end
        Configuration["Native Engine Status"] = tostring(ChosenSource)
            .. " selected · checked against " .. tostring(#NativeCandidates)
            .. " native candidate(s), rejected " .. tostring(RejectedImmediateMate)
            .. " immediate-mate blunder(s), and used deeper RoBot search"
    end

    local NativeDepthText = ChosenNative.ReportedDepth and tostring(ChosenNative.ReportedDepth) or "not exposed"
    Configuration["LuaEng+ Depth Status"] = string.format(
        "preferred d%d · max d%d · RoBot completed d%d · %dk nodes / %dms budget · native d20 / %s · NNUE blend %.2f",
        RootPreferredDepth, RootDepth, RootAuditDepth, math.floor(RootNodes/1000), RootTimeMs,
        NativeDepthText, tonumber(NNUEStatus.Blend) or NNUEDesiredBlend
    )
    if Configuration["LuaEng+ Depth Status Proxy"] then
        Configuration["LuaEng+ Depth Status Proxy"].Text = Configuration["LuaEng+ Depth Status"]
    end
    Configuration["Native Engine Status"] = tostring(Configuration["Native Engine Status"])
        .. " · " .. Configuration["LuaEng+ Depth Status"]

    local ChosenWhiteEval = ChosenScore * RootSideSign
    local LocalMateApplies = LocalBaselineMove == ChosenMove
    return {
        Move = ChosenMove,
        Evaluation = ChosenWhiteEval,
        ScorePawns = ChosenScore,
        Mate = LocalMateApplies and LocalBaselineMate
            or (ChosenNativeAudit and tonumber(ChosenNativeAudit.Mate) or nil),
        HasForcedMate = LocalMateApplies and RootAudit.HasForcedMate == true or false,
        Continuation = table.concat(ChosenPV, " "),
        Depth = LocalMateApplies and RootAuditDepth
            or (ChosenNativeAudit and tonumber(ChosenNativeAudit.Depth) or CandidateAuditDepth),
        EngineKind = "LuaEng+",
        LuaEngPlusSelected = true,
        NativeEngine = ChosenSource,
        LocalReplyVerified = true,
        LocalBaselineAccepted = LocalBaselineAccepted,
        NativeCandidatesChecked = #NativeCandidates,
        RequestedDepth = RootDepth,
        PreferredDepth = RootPreferredDepth,
        MaximumDepth = RootDepth,
        AchievedDepth = RootAuditDepth,
        NativeRequestedDepth = 20,
        NativeReportedDepth = ChosenNative.ReportedDepth,
        NNUEUsed = NNUEStatus.Enabled == true,
        NNUEMode = NNUEStatus.Mode,
        NNUEBlend = NNUEStatus.Blend,
    }
end

-- Legacy function-name alias only; engine mode values remain canonical LuaEng+.
Configuration.BuildOtherEngineResult = Configuration.BuildLuaEngPlusResult

local function GetSecondEngineDecision(Fen, StockfishResult, Session)
    if not Configuration["Use Second Engine"] or not StockfishResult
    or StockfishResult.Mate ~= nil or not GetUCI(StockfishResult.Move) then
        return nil
    end

    local Touch = UserInputService.TouchEnabled
    local RootAnalysis, RootError = RunSecondEngine(Fen,nil,nil,nil,false,Session)
    if not RootAnalysis or RootAnalysis.ScorePawns == nil then
        Configuration["Second Engine Status"] = "offline: " .. string.sub(tostring(RootError or "no result"), 1, 48)
        return nil
    end

    Configuration["Second Engine Last Score"] = RootAnalysis.ScorePawns
    Configuration["Second Engine Last Depth"] = RootAnalysis.Depth
    Configuration["Local Draw Claim Status"] = RootAnalysis.ShouldClaimDraw
        and ("claim available · "..tostring(RootAnalysis.ClaimType or "draw rule"))
        or (RootAnalysis.ClaimAvailable and ("claim available but continuing · "..tostring(RootAnalysis.ClaimType or "draw rule")) or "no current claim")
    if RootAnalysis.Depth < 2 then
        Configuration["Second Engine Status"] = "analysis too shallow; Stockfish retained"
        return nil
    end
    if RootAnalysis.Move == StockfishResult.Move then
        Configuration["Second Engine Status"] = string.format(
            "RoBot agrees with Stockfish · d%d · %d nodes",
            RootAnalysis.Depth, RootAnalysis.Nodes
        )
        if RootAnalysis.Mate ~= nil then
            return {Move=RootAnalysis.Move, SameMove=true,
                Note="RoBot and Stockfish agree on a forced-mate line",
                Mate=RootAnalysis.Mate,HasForcedMate=RootAnalysis.HasForcedMate==true,
                ScorePawns=RootAnalysis.ScorePawns}
        end
        return nil
    end

    -- Evaluate Stockfish's chosen move with the second engine too. A disagreement
    -- alone is not enough: only a sizeable independent score gap can nominate a switch.
    local StockfishChildFen = ApplyUciToFen(Fen, StockfishResult.Move)
    if not StockfishChildFen then
        Configuration["Second Engine Status"] = "disagrees; Stockfish kept (child FEN unavailable)"
        return nil
    end

    local ReplyDepth = math.max(2, RootAnalysis.Depth - 1)
    local ReplyNodeLimit = Touch and 8000 or 18000
    local ReplyTimeLimit = Touch and 150 or 260
    local StockfishChild = RunSecondEngine(
        StockfishChildFen, ReplyDepth, ReplyNodeLimit, ReplyTimeLimit, true, Session, true, Fen
    )
    if not StockfishChild or StockfishChild.ScorePawns == nil or StockfishChild.Depth < 1 then
        Configuration["Second Engine Status"] = "disagrees; Stockfish kept (comparison unavailable)"
        return nil
    end

    -- Child side-to-move is the opponent, so negate to compare from Move Assist's root perspective.
    local StockfishMoveScore = -StockfishChild.ScorePawns
    local SecondaryMoveScore = RootAnalysis.ScorePawns
    local EstimatedEdge = SecondaryMoveScore - StockfishMoveScore

    local StyleName = Configuration["Play Style"] or "Magnus"
    local Rate = tonumber(Configuration["Inaccuracy Rate"]) or 0
    local Target = Configuration["Active Performance Target"]
        or Configuration["Performance Target"] or "90-94"
    local RequiredEdge = 0.40
    if Target == "96-98" or Target == "98-100" then
        RequiredEdge = 0.22
    elseif StyleName == "700 Elo" then
        RequiredEdge = 0.95
    elseif StyleName == "1 Elo" then
        RequiredEdge = 1.80
    elseif Rate >= 500 then
        RequiredEdge = 1.10
    end

    if EstimatedEdge >= RequiredEdge and RootAnalysis.Move ~= StockfishResult.Move then
        local Note = string.format(
            "RoBot hybrid search preferred %s (estimated +%.2f pawns over Stockfish choice)",
            RootAnalysis.Move, EstimatedEdge
        )
        Configuration["Second Engine Status"] = string.format(
            "suggests %s · +%.2fp · audit pending",
            RootAnalysis.Move, EstimatedEdge
        )
        return {Move = RootAnalysis.Move, Note = Note, Edge = EstimatedEdge,
            Mate = RootAnalysis.Mate, HasForcedMate = RootAnalysis.HasForcedMate == true,
            ScorePawns = RootAnalysis.ScorePawns}
    end

    Configuration["Second Engine Status"] = string.format(
        "disagrees; Stockfish retained · edge %.2fp",
        EstimatedEdge
    )
    return nil
end

--// Five specialist evaluators ------------------------------------------------
-- These five analysis agents score independent features. They are not five
-- additional alpha-beta engines; Stockfish and Commanding Engine remain the
-- actual move-search engines. Specialist results are diagnostics/cross-checks.
local function RunFiveSpecialists(Fen)
    if not Configuration["Use Five Specialists"] then
        Configuration["Five Specialist Status"]="disabled"
        Configuration["Five Specialist Scores"]=nil
        UpdateFiveSpecialistsDisplay(nil)
        return nil
    end
    if type(SecondaryEngine)~="table" or type(SecondaryEngine.EvaluateSpecialists)~="function" then
        Configuration["Five Specialist Status"]="local evaluators unavailable"
        UpdateFiveSpecialistsDisplay(nil)
        return nil
    end
    local Ok,Data=pcall(function()
        return SecondaryEngine.EvaluateSpecialists(Fen)
    end)
    if not Ok or type(Data)~="table" then
        Configuration["Five Specialist Status"]="evaluation failed"
        UpdateFiveSpecialistsDisplay(nil)
        return nil
    end
    Configuration["Five Specialist Scores"]=Data
    Configuration["Five Specialist Status"]="five feature evaluations ready"
    UpdateFiveSpecialistsDisplay(Data)
    return Data
end

local function HasSpecialistTacticalWarning(Data, Fen)
    if type(Data)~="table" then return false end
    local BotColor=type(Fen)=="string" and Fen:match("%s([wb])%s") or nil
    local Perspective=BotColor=="w" and 1 or (BotColor=="b" and -1 or nil)
    if not Perspective then return false end
    local TacticsForBot=(tonumber(Data.Tactics) or 0)*Perspective
    local KingSafetyForBot=(tonumber(Data.KingSafety) or 0)*Perspective
    return TacticsForBot<=-135 or KingSafetyForBot<=-145
end

--// Stockfish API -------------------------------------------------------------
-- Provider-aware Stockfish adapter:
--   * StockfishOnline GET API (currently documented as Stockfish 17.1, depth <=15)
--   * Chess-API POST endpoint (provider advertises Stockfish 19 NNUE, depth <=18)
--   * Custom HTTPS GET/POST adapters supplied by the user
-- Every response is normalized, score-perspective tagged, PV-trimmed, and locally
-- checked against the current FEN before it can be selected.

do -- Keep provider helpers out of the main chunk's 200-local Luau ceiling.
local function IsFiniteNumber(Value)
    local Number = tonumber(Value)
    return Number ~= nil and Number == Number and Number ~= math.huge and Number ~= -math.huge
end

local function SafeNumber(Value, Minimum, Maximum)
    if not IsFiniteNumber(Value) then return nil end
    local Number = tonumber(Value)
    if Minimum and Number < Minimum then return nil end
    if Maximum and Number > Maximum then return nil end
    return Number
end

local function JoinUciArray(Values)
    if type(Values) ~= "table" then return nil end
    local Output = {}
    for _, Value in ipairs(Values) do
        local UCI = GetUCI(Value)
        if not UCI then break end
        Output[#Output + 1] = UCI
    end
    return #Output > 0 and table.concat(Output, " ") or nil
end

local function ExtractPvString(Data)
    local Raw = Data.continuation or Data.pv or Data.PV or Data.continuationArr or Data.pvMoves
    if type(Raw) == "table" then return JoinUciArray(Raw) end
    if type(Raw) == "string" then
        local Tokens = {}
        for Token in Raw:gmatch("%S+") do
            local UCI = GetUCI(Token)
            if not UCI then break end
            Tokens[#Tokens + 1] = UCI
        end
        return #Tokens > 0 and table.concat(Tokens, " ") or nil
    end
    return nil
end

local function NormalizeProviderMove(Data)
    local RawMove = Data.bestmove or Data.bestMove or Data.best_move or Data.move or Data.uci or Data.lan
    if type(RawMove) == "table" then
        RawMove = RawMove.uci or RawMove.move or RawMove.lan
    end
    if type(RawMove) ~= "string" and type(Data.from)=="string" and type(Data.to)=="string" then
        RawMove = Data.from .. Data.to .. tostring(Data.promotion or "")
    end
    if type(RawMove) ~= "string" then return nil end
    local Move = RawMove:match("^bestmove%s+(%S+)") or RawMove:match("^(%S+)")
    Move = GetUCI(Move)
    if Move and Move:sub(5,5)=="" and type(Data.promotion)=="string" then
        local Promo = string.lower(Data.promotion)
        if Promo:match("^[qrbn]$") then Move = Move .. Promo end
    end
    return Move
end

local function NormalizeStockfishPayload(Data, Provider)
    if type(Data) ~= "table" then return nil, "JSON root is not an object" end
    if Data.success == false then return nil, tostring(Data.error or Data.message or "endpoint reported failure") end
    if Data.success ~= nil and Data.success ~= true then
        return nil, "success field is neither true nor absent"
    end
    local ResponseType = string.lower(tostring(Data.type or ""))
    -- Chess-API streams `move` updates before its final `bestmove`; never treat
    -- an interim candidate as the completed search result.
    if ResponseType ~= "" and ResponseType ~= "bestmove" then
        return nil, "provider returned non-final response type " .. ResponseType
    end

    local Move = NormalizeProviderMove(Data)
    if not Move then return nil, "missing or invalid UCI bestmove" end

    -- Both supported public services describe their main evaluation from White's
    -- perspective. `centipawns` is cp; `evaluation`/`eval` are pawn units.
    local Evaluation = SafeNumber(Data.evaluation, -200, 200)
    if Evaluation == nil then Evaluation = SafeNumber(Data.eval, -200, 200) end
    if Evaluation == nil and type(Data.score) == "table" then
        local Cp = SafeNumber(Data.score.cp, -20000, 20000)
        if Cp ~= nil then Evaluation = Cp / 100 end
    elseif Evaluation == nil and type(Data.score) == "number" then
        local Cp = SafeNumber(Data.score, -20000, 20000)
        if Cp ~= nil then Evaluation = Cp / 100 end
    end
    if Evaluation == nil then
        local Centipawns = SafeNumber(Data.centipawns, -20000, 20000)
        if Centipawns ~= nil then Evaluation = Centipawns / 100 end
    end
    local Mate = SafeNumber(Data.mate, -1000, 1000)
    if Mate == nil and type(Data.score)=="table" then Mate = SafeNumber(Data.score.mate, -1000, 1000) end
    if Evaluation ~= nil then Evaluation = math.clamp(Evaluation, -100, 100) end
    if Mate ~= nil then Mate = math.floor(Mate) end

    local PV = ExtractPvString(Data)
    local Depth = SafeNumber(Data.depth, 1, 100)
    local ProviderName = type(Provider)=="table" and Provider.Name or "Stockfish provider"
    local EngineVersion = tostring(Data.engine or Data.version or Data.name or Data.engineVersion
        or (type(Provider)=="table" and Provider.ReportedEngine) or "version not reported")

    -- Accept explicit alternatives from providers that return an array of lines.
    -- The parser recognizes common REST response shapes; absent alternatives are
    -- simply omitted rather than synthesized from one PV.
    local RawLines = Data.pvs or Data.variations or Data.lines or Data.multiPv or Data.variants
    local PVLines = {}
    if type(RawLines) == "table" then
        for Rank, LineData in ipairs(RawLines) do
            if Rank > 8 then break end
            if type(LineData)=="table" then
                local LineMove = NormalizeProviderMove(LineData)
                local LinePv = ExtractPvString(LineData) or (type(LineData.moves)=="string" and LineData.moves or nil)
                if not LineMove and LinePv then LineMove = GetUCI(LinePv:match("^(%S+)")) end
                if LineMove then
                    local Cp = SafeNumber(LineData.cp, -20000, 20000)
                    local Eval = SafeNumber(LineData.eval or LineData.evaluation, -200, 200)
                    if Eval == nil and Cp ~= nil then Eval = Cp/100 end
                    if Eval == nil then
                        local Cps = SafeNumber(LineData.centipawns, -20000, 20000)
                        if Cps ~= nil then Eval=Cps/100 end
                    end
                    PVLines[#PVLines+1] = {
                        Rank=Rank, Move=LineMove, Pv=LinePv or LineMove,
                        ScorePawns=Eval, Mate=SafeNumber(LineData.mate,-1000,1000),
                    }
                end
            end
        end
    end

    return {
        Move = Move,
        Evaluation = Evaluation,
        Mate = Mate,
        Continuation = PV or "",
        PVLines = PVLines,
        Depth = Depth,
        EngineVersion = string.sub(EngineVersion,1,72),
        Provider = ProviderName,
        ScorePerspective = "white",
        ResponseType = ResponseType ~= "" and ResponseType or "unspecified",
        Nodes = SafeNumber(Data.nodes, 0, 1e12),
        TimeMs = SafeNumber(Data.time or Data.timeMs, 0, 1e9),
        WinChance = SafeNumber(Data.winChance, 0, 100),
        TaskId = type(Data.taskId)=="string" and Data.taskId or nil,
    }
end

Configuration.NormalizeStockfishPayload = function(Data, Provider)
    return NormalizeStockfishPayload(Data, Provider)
end

local function ValidateStockfishPv(Fen, Pv)
    if type(Pv) ~= "string" or Pv == "" then return "" end
    local CurrentFen = Fen
    local Valid = {}
    for Token in Pv:gmatch("%S+") do
        local Move = GetUCI(Token)
        if not Move or not SecondaryEngine.IsLegalMove(CurrentFen, Move) then break end
        local NextFen = ApplyUciToFen(CurrentFen, Move)
        if not NextFen then break end
        Valid[#Valid+1] = Move
        CurrentFen = NextFen
        if #Valid >= 30 then break end
    end
    return table.concat(Valid, " ")
end

local function GetProviderHeaders(Provider)
    -- Deliberately send only protocol/content-negotiation headers. No API keys,
    -- cookies, bearer tokens, custom headers or provider credentials are attached.
    local Headers = {Accept="application/json"}
    if Provider.Method == "POST" then Headers["Content-Type"] = "application/json" end
    return Headers
end

local function BuildProviderRequest(Provider, Fen, Depth)
    local Url, Body
    if Provider.Method == "POST" then
        Url = Provider.URL
        local Variants = math.clamp(math.floor(tonumber(Configuration["Stockfish Variants"]) or 1),1,5)
        local ThinkingMs = math.clamp(math.floor(tonumber(Configuration["Stockfish Max Thinking Ms"]) or 80),10,100)
        local TaskId = HttpService:GenerateGUID(false)
        local RequestData = {
            fen=Fen, depth=Depth, variants=Variants, maxThinkingTime=ThinkingMs, taskId=TaskId,
        }
        Body = HttpService:JSONEncode(RequestData)
        return {Url=Url,Method="POST",Headers=GetProviderHeaders(Provider),Body=Body}, TaskId
    end
    Url = Configuration.BuildStockfishEndpointUrl(Provider.URL, Fen, Depth)
    if not Url then return nil, "invalid provider URL" end
    return {Url=Url,Method="GET",Headers=GetProviderHeaders(Provider)}, nil
end

function Configuration.BuildStockfishEndpointUrl(Endpoint, Fen, Depth)
    local EncodedFen = HttpService:UrlEncode(Fen)
    local Url = tostring(Endpoint or "")
    if Url == "" then return nil, "empty endpoint" end
    local HasFenPlaceholder = Url:find("{fen}", 1, true) ~= nil
    local HasDepthPlaceholder = Url:find("{depth}", 1, true) ~= nil
    Url = Url:gsub("{fen}", function() return EncodedFen end)
    Url = Url:gsub("{depth}", function() return tostring(Depth) end)
    if not HasFenPlaceholder then
        if Url:match("[?&]fen=$") then
            Url = Url .. EncodedFen
        else
            Url = Url .. (Url:find("?", 1, true) and "&" or "?") .. "fen=" .. EncodedFen
        end
    end
    if not HasDepthPlaceholder and not Url:find("[?&]depth=", 1) then
        Url = Url .. "&depth=" .. tostring(Depth)
    end
    if not Url:match("^https://") then return nil, "endpoint must use HTTPS" end
    return Url
end

Configuration.Best_Move = function(Fen, RequestToken)
    local WasPreviouslyUnavailable = tostring(Configuration["Stockfish JSON Status"] or ""):find("invalid/unavailable",1,true) ~= nil
    Configuration["Stockfish JSON Status"] = "probing Stockfish providers"
    Configuration["Stockfish Request Count"] = (tonumber(Configuration["Stockfish Request Count"]) or 0) + 1
    local Success, Response = pcall(function()
        local CurrentDepth = tonumber(Configuration["Current Depth"]) or ENGINE_DEPTH
        local Style = PlayStyles[Configuration["Play Style"] or "Magnus"] or PlayStyles.Magnus
        local ActiveTarget = Configuration["Active Performance Target"] or Configuration["Performance Target"]
        if ActiveTarget == "96-98" or ActiveTarget == "98-100" then
            CurrentDepth = ENGINE_DEPTH
        elseif Configuration["Grandmaster Mode"] and (Style.MaxDepth or 0) >= 12 then
            CurrentDepth = Style.MaxDepth
        end
        CurrentDepth = math.clamp(math.floor(CurrentDepth),1,18)

        local function IsRequestCancelled()
            return (RequestToken ~= nil and RequestToken ~= Configuration["Request Token"])
                or Closed or not Gui.Parent
        end

        local Providers = Configuration["Stockfish Providers"]
        if type(Providers) ~= "table" or #Providers == 0 then
            Providers = {
                {Name="ChessAPI",URL="https://chess-api.com/v1",Method="POST",Parser="ChessAPI",MaxDepth=18,Timeout=14,ReportedEngine="Stockfish 19 NNUE (provider-declared)"},
                {Name="StockfishOnline",URL=API_URL,Method="GET",Parser="StockfishOnline",MaxDepth=15,Timeout=8,ReportedEngine="Stockfish 17.1 (service-declared)"},
            }
        end
        local Attempts = math.clamp(math.floor(tonumber(Configuration["Stockfish Provider Attempts"]) or 3),1,math.min(4,#Providers))
        local StartIndex = math.clamp(math.floor(tonumber(Configuration["Stockfish Provider Index"]) or 1),1,#Providers)
        local Errors = {}
        local EligibleIndexes = {}
        local HealthTable = Configuration["Stockfish Endpoint Health"] or {}
        for Offset=0,#Providers-1 do
            local Index=((StartIndex+Offset-1)%#Providers)+1
            local Candidate=Providers[Index]
            local Health=type(Candidate)=="table" and HealthTable[Candidate.URL] or nil
            if not Health or (tonumber(Health.RetryAfter) or 0)<=os.clock() then
                EligibleIndexes[#EligibleIndexes+1]=Index
            end
        end
        if #EligibleIndexes==0 then
            Configuration["Stockfish JSON Status"]="providers cooling down · RoBot available"
            error("all Stockfish providers are in backoff cooldown")
        end
        Attempts=math.min(Attempts,#EligibleIndexes)

        for Attempt=1,Attempts do
            if IsRequestCancelled() then error("Stockfish request cancelled") end
            local ProviderIndex = EligibleIndexes[Attempt]
            local Provider = Providers[ProviderIndex]
            if type(Provider)=="table" and type(Provider.URL)=="string" then
                local ProviderDepth = math.clamp(math.floor(CurrentDepth),1,tonumber(Provider.MaxDepth) or 15)
                local RequestOptions, TaskIdOrError = BuildProviderRequest(Provider,Fen,ProviderDepth)
                local ProviderError = TaskIdOrError
                if RequestOptions then
                    local StartedAt = os.clock()
                    local HttpResult, HttpError = PerformHttpRequest(
                        RequestOptions, math.clamp(tonumber(Provider.Timeout) or 8,2,15), IsRequestCancelled
                    )
                    local Latency = (os.clock()-StartedAt)*1000
                    if not HttpResult then
                        ProviderError = HttpError or "HTTP request failed"
                    elseif type(HttpResult.Body) ~= "string" or HttpResult.Body == "" then
                        ProviderError = "empty response body"
                    else
                        local DecodeOk, Payload = pcall(function() return HttpService:JSONDecode(HttpResult.Body) end)
                        if not DecodeOk then
                            ProviderError = "malformed JSON: "..string.sub(tostring(Payload),1,60)
                        else
                            local Normalized, NormalizeError = NormalizeStockfishPayload(Payload,Provider)
                            if not Normalized then
                                ProviderError = NormalizeError
                            elseif TaskIdOrError and Normalized.TaskId and Normalized.TaskId ~= TaskIdOrError then
                                ProviderError = "response taskId mismatch"
                            elseif not ApplyUciToFen(Fen,Normalized.Move)
                                or not SecondaryEngine.IsLegalMove(Fen,Normalized.Move) then
                                ProviderError = "provider returned illegal or stale move"
                            else
                                local VerifiedPV = ValidateStockfishPv(Fen,Normalized.Continuation)
                                Normalized.Continuation = VerifiedPV
                                local GoodLines = {}
                                for _, Line in ipairs(Normalized.PVLines or {}) do
                                    local LinePV = ValidateStockfishPv(Fen,Line.Pv)
                                    local PvFirst = GetUCI(LinePV:match("^(%S+)"))
                                    local First = GetUCI(Line.Move) or PvFirst
                                    if First and (not PvFirst or PvFirst == First)
                                        and SecondaryEngine.IsLegalMove(Fen,First) and ApplyUciToFen(Fen,First) then
                                        Line.Move = First
                                        Line.Pv = LinePV ~= "" and LinePV or First
                                        GoodLines[#GoodLines+1] = Line
                                    end
                                end
                                Normalized.PVLines = GoodLines
                                Normalized.Provider = Provider.Name
                                Normalized.Depth = Normalized.Depth or ProviderDepth
                                Normalized.LatencyMs = Latency
                                Configuration["Stockfish Provider Index"] = ProviderIndex
                                Configuration["Stockfish Last Provider"] = Provider.Name
                                Configuration["Stockfish Last Latency Ms"] = Latency
                                local OldAverage = tonumber(Configuration["Stockfish Average Latency Ms"]) or 0
                                Configuration["Stockfish Average Latency Ms"] = OldAverage <= 0 and Latency or (OldAverage*0.75+Latency*0.25)
                                Configuration["Stockfish Success Count"] = (tonumber(Configuration["Stockfish Success Count"]) or 0)+1
                                Configuration["Stockfish Last PV Count"] = #GoodLines
                                Configuration["Stockfish Last Score Perspective"] = "white"
                                Configuration["Stockfish Engine Version"] = string.sub(Normalized.EngineVersion,1,72)
                                Configuration["Stockfish JSON Status"] = string.format(
                                    "healthy · %s · depth %s · %dms",Provider.Name,tostring(Normalized.Depth),math.floor(Latency)
                                )
                                Configuration["Stockfish Valid Since"] = os.clock()
                                Configuration["Stockfish Last Error"] = nil
                                local Health = Configuration["Stockfish Endpoint Health"] or {}
                                Configuration["Stockfish Endpoint Health"] = Health
                                Health[Provider.URL] = {LastSuccess=os.clock(),Failures=0,LastLatencyMs=Latency}
                                local ProviderDiagnostics = Configuration["Stockfish Provider Diagnostics"] or {}
                                Configuration["Stockfish Provider Diagnostics"] = ProviderDiagnostics
                                ProviderDiagnostics[Provider.Name] = {
                                    LastSuccess=os.clock(),LatencyMs=Latency,Depth=Normalized.Depth,
                                    Version=Normalized.EngineVersion,Failures=0,
                                }
                                if WasPreviouslyUnavailable then
                                    Configuration["Stockfish Recovery Count"] = (tonumber(Configuration["Stockfish Recovery Count"]) or 0)+1
                                end
                                return Normalized
                            end
                        end
                    end
                    if IsRequestCancelled() then error("Stockfish request cancelled") end
                end

                Errors[#Errors+1] = string.format("%s:%s",tostring(Provider.Name or ProviderIndex),string.sub(tostring(ProviderError or "unknown"),1,76))
                local Health = Configuration["Stockfish Endpoint Health"] or {}
                Configuration["Stockfish Endpoint Health"] = Health
                local Prior = Health[Provider.URL] or {Failures=0}
                Prior.Failures = (tonumber(Prior.Failures) or 0)+1
                Prior.LastError = tostring(ProviderError or "unknown")
                Prior.LastFailure = os.clock()
                Prior.RetryAfter = os.clock()+math.min(30,0.5*(2^math.min(Prior.Failures,6)))
                Health[Provider.URL] = Prior
                local ProviderDiagnostics = Configuration["Stockfish Provider Diagnostics"] or {}
                Configuration["Stockfish Provider Diagnostics"] = ProviderDiagnostics
                ProviderDiagnostics[Provider.Name or tostring(ProviderIndex)] = {
                    LastFailure=os.clock(),Error=string.sub(tostring(ProviderError or "unknown"),1,100),Failures=Prior.Failures,
                }
            end
            if Attempt < Attempts then task.wait(math.min(0.8,0.18*(2^(Attempt-1)))) end
        end
        error("all Stockfish providers failed: "..table.concat(Errors," | "))
    end)

    if not Success then
        local ErrorText = string.sub(tostring(Response),1,150)
        Configuration["Stockfish Failure Count"] = (tonumber(Configuration["Stockfish Failure Count"]) or 0)+1
        Configuration["Stockfish Last Error"] = ErrorText
        Configuration["Stockfish JSON Status"] = "invalid/unavailable · "..ErrorText
        return nil,tostring(Response)
    end
    return Response
end

SecondaryEngine.GetStockfishDiagnostics = function()
    return {
        Status=Configuration["Stockfish JSON Status"],
        LastProvider=Configuration["Stockfish Last Provider"],
        EngineVersion=Configuration["Stockfish Engine Version"],
        LastLatencyMs=Configuration["Stockfish Last Latency Ms"],
        AverageLatencyMs=Configuration["Stockfish Average Latency Ms"],
        Requests=Configuration["Stockfish Request Count"],
        Successes=Configuration["Stockfish Success Count"],
        Failures=Configuration["Stockfish Failure Count"],
        Recoveries=Configuration["Stockfish Recovery Count"],
        LastPVCount=Configuration["Stockfish Last PV Count"],
        ProviderDiagnostics=table.clone(Configuration["Stockfish Provider Diagnostics"] or {}),
    }
end
SecondaryEngine.PublicAPI.GetStockfishDiagnostics = SecondaryEngine.GetStockfishDiagnostics
end -- Stockfish provider helper scope

--// Syzygy tablebase adapter --------------------------------------------------
-- Uses the public Lichess Syzygy HTTP API only for <=7-piece positions with
-- no castling rights. A bounded positive-result cache and a conservative
-- request gap avoid repeatedly probing the shared public service. For heavy
-- offline use, integrate local Fathom/table files instead of polling this API.
do
local function CountFENPieces(Fen)
    local placement = tostring(Fen or ""):match("^(%S+)")
    if not placement then return nil end
    local count = 0
    for piece in placement:gmatch("[pnbrqkPNBRQK]") do count=count+1 end
    return count
end
local syzygyCache, syzygyCacheOrder = {}, {}
local syzygyLastRequest = 0
local SYZYGY_CACHE_LIMIT = 128
local SYZYGY_REQUEST_GAP = 1.25

Configuration.ProbeSyzygyTablebase = function(Fen, RequestToken)
    if Configuration["Use Syzygy Tablebase"] ~= true then return nil,"disabled" end
    local pieceCount=CountFENPieces(Fen)
    if not pieceCount or pieceCount>7 or pieceCount<2 then
        Configuration["Syzygy Status"] = "skipped · tablebase supports <=7 pieces"
        return nil,"outside supported piece range"
    end
    local castling=select(3,Fen:match("^(%S+)%s+(%S+)%s+(%S+)%s+(%S+)"))
    if castling and castling~="-" then
        Configuration["Syzygy Status"] = "skipped · castling rights remain"
        return nil,"castling rights are not tablebase positions"
    end
    local cacheKey=tostring(Fen)
    local cached=syzygyCache[cacheKey]
    if cached then
        Configuration["Syzygy Status"]="cache hit · "..tostring(cached.TablebaseCategory)
        return table.clone(cached)
    end
    local function cancelled()
        return (RequestToken~=nil and RequestToken~=Configuration["Request Token"])
            or Closed or not Gui.Parent
    end
    local elapsed=os.clock()-syzygyLastRequest
    if elapsed<SYZYGY_REQUEST_GAP then
        Configuration["Syzygy Status"]="skipped · public tablebase cooldown"
        return nil,"tablebase request cooldown"
    end
    if cancelled() then return nil,"request cancelled" end
    syzygyLastRequest=os.clock()
    local url="https://tablebase.lichess.ovh/standard?fen="..HttpService:UrlEncode(Fen)
    local response,requestError=PerformHttpRequest({Url=url,Method="GET",
        Headers={Accept="application/json"}},Configuration["Syzygy Timeout"],cancelled)
    if not response then
        Configuration["Syzygy Status"]="unavailable · "..string.sub(tostring(requestError),1,70)
        return nil,requestError
    end
    local decodedOk,data=pcall(function() return HttpService:JSONDecode(response.Body) end)
    if not decodedOk or type(data)~="table" or type(data.moves)~="table" then
        Configuration["Syzygy Status"]="invalid response · JSON/schema"
        return nil,"tablebase JSON/schema invalid"
    end
    local category=tostring(data.category or "unknown")
    local definitive={win=true,["syzygy-win"]=true,draw=true,loss=true,
        ["syzygy-loss"]=true,["cursed-win"]=true,["blessed-loss"]=true}
    if not definitive[category] then
        Configuration["Syzygy Status"]="no definitive probe · "..category
        return nil,"tablebase category is not definitive"
    end
    local best=data.moves[1]
    local move=type(best)=="table" and string.lower(tostring(best.uci or "")) or ""
    if move=="" or not SecondaryEngine.IsLegalMove(Fen,move) then
        Configuration["Syzygy Status"]="rejected · no legal best move"
        return nil,"tablebase move failed local legality check"
    end
    local dtz=tonumber(best.dtz or data.dtz)
    local dtm=tonumber(best.dtm or data.dtm)
    local detail="Syzygy "..category
    if dtz then detail=detail.." · DTZ "..tostring(dtz) end
    if dtm then detail=detail.." · DTM "..tostring(dtm) end
    local result={Move=move,Evaluation=nil,Mate=nil,Depth="TB",Continuation=detail,
        Tablebase=true,TablebaseCategory=category,DTZ=dtz,DTM=dtm,PieceCount=pieceCount}
    syzygyCache[cacheKey]=result
    syzygyCacheOrder[#syzygyCacheOrder+1]=cacheKey
    while #syzygyCacheOrder>SYZYGY_CACHE_LIMIT do
        local oldest=table.remove(syzygyCacheOrder,1)
        syzygyCache[oldest]=nil
    end
    Configuration["Syzygy Status"]="hit · "..category.." · "..pieceCount.." pieces"
    return table.clone(result)
end
end

-- Lichess Cloud Eval is a cache, not a live engine. It may return no result for
-- many positions. In that case this code safely keeps the Stockfish best move.
local function GetMultiPVCacheKey(Fen)
    -- Fullmove number does not change the position's analysis. Keep the halfmove
    -- clock because it can affect fifty-move-rule decisions.
    local Placement, Turn, Castling, EnPassant, Halfmove = Fen:match(
        "^(%S+)%s+(%S+)%s+(%S+)%s+(%S+)%s*(%d*)"
    )
    if not Placement then
        return Fen
    end
    return table.concat({Placement, Turn, Castling, EnPassant, Halfmove ~= "" and Halfmove or "0"}, " ")
end

local function RememberMultiPV(CacheKey, Data)
    if not MultiPVSessionCache[CacheKey] then
        table.insert(MultiPVSessionCacheOrder, CacheKey)
    end
    MultiPVSessionCache[CacheKey] = Data
    while #MultiPVSessionCacheOrder > MULTIPV_SESSION_CACHE_LIMIT do
        local Oldest = table.remove(MultiPVSessionCacheOrder, 1)
        if Oldest then
            MultiPVSessionCache[Oldest] = nil
        end
    end
end

local function RequestCloudCandidates(Fen, StockfishResult)
    if not Configuration["Use MultiPV"] then
        SetMultiPVStatus("disabled", 0, 0, "not requested")
        return nil, "MultiPV disabled"
    end

    -- Prefer fresh alternatives returned by a Stockfish provider (if it supports
    -- variants). They are already move-verified by Best_Move; cloud cache is next.
    if type(StockfishResult)=="table" and type(StockfishResult.PVLines)=="table"
        and #StockfishResult.PVLines>1 then
        local DirectCandidates, DirectLines = {}, {}
        local RootSide = Fen:match("%s([wb])%s")
        local Perspective = RootSide=="w" and 1 or -1
        for Rank, Line in ipairs(StockfishResult.PVLines) do
            local First = GetUCI(Line.Move)
            if First and SecondaryEngine.IsLegalMove(Fen,First) then
                local WhiteScore = tonumber(Line.ScorePawns)
                local SideScore = WhiteScore and (WhiteScore * Perspective) or nil
                DirectLines[#DirectLines+1] = {
                    Rank=Rank,Move=First,Pv=Line.Pv or First,
                    Cp=SideScore and math.floor(SideScore*100) or nil,
                    ScorePawns=SideScore,
                    Mate=Line.Mate,
                }
                if SideScore ~= nil then
                    DirectCandidates[#DirectCandidates+1] = {
                        Rank=Rank,Move=First,Score=SideScore,Pv=Line.Pv or First,
                        Cp=math.floor(SideScore*100),
                    }
                end
            end
        end
        local HasMainLine = false
        for _, Candidate in ipairs(DirectCandidates) do
            if Candidate.Move == StockfishResult.Move then HasMainLine = true; break end
        end
        if not HasMainLine and tonumber(StockfishResult.Evaluation) ~= nil then
            local MainScore = tonumber(StockfishResult.Evaluation) * Perspective
            DirectLines[#DirectLines+1] = {
                Rank=0,Move=StockfishResult.Move,Pv=StockfishResult.Continuation or StockfishResult.Move,
                Cp=math.floor(MainScore*100),ScorePawns=MainScore,Mate=StockfishResult.Mate,
            }
            DirectCandidates[#DirectCandidates+1] = {
                Rank=0,Move=StockfishResult.Move,Score=MainScore,
                Pv=StockfishResult.Continuation or StockfishResult.Move,Cp=math.floor(MainScore*100),
            }
        end
        if #DirectLines>1 then
            table.sort(DirectCandidates,function(A,B) return A.Score>B.Score end)
            SetMultiPVStatus("STOCKFISH PROVIDER VARIANTS",#DirectLines,StockfishResult.Depth,
                tostring(StockfishResult.Provider or "Stockfish").." · fresh response")
            return {Candidates=DirectCandidates,Lines=DirectLines,LineCount=#DirectLines,
                Depth=StockfishResult.Depth,Fen=Fen,Source="Stockfish provider"}
        end
    end

    -- Reuse a result for the same FEN during this script session.
    local CacheKey = GetMultiPVCacheKey(Fen)
    local SessionCached = MultiPVSessionCache[CacheKey]
    if SessionCached then
        Configuration["MultiPV Cache Hits"] = (tonumber(Configuration["MultiPV Cache Hits"]) or 0) + 1
        SetMultiPVStatus("SESSION CACHE HIT", SessionCached.LineCount, SessionCached.Depth,
            "cached result · " .. tostring(SessionCached.LineCount) .. " lines")
        return SessionCached
    end

    local Now = os.clock()
    if Now < Configuration["Next Cloud Request"] then
        local Remaining = math.max(0, Configuration["Next Cloud Request"] - Now)
        SetMultiPVStatus(string.format("cooldown %.1fs", Remaining), 0, 0, "not used")
        return nil, "Cloud Eval cooldown"
    end
    Configuration["Next Cloud Request"] = Now + CLOUD_REQUEST_GAP
    Configuration["MultiPV Cache Misses"] = (tonumber(Configuration["MultiPV Cache Misses"]) or 0) + 1
    SetMultiPVStatus("requesting up to " .. tostring(CLOUD_MULTI_PV) .. " cached lines", 0, 0, "pending")

    local Success, Result = pcall(function()
        local Response, RequestError = PerformHttpRequest({
            Url = CLOUD_EVAL_URL .. HttpService:UrlEncode(Fen)
                .. "&multiPv=" .. tostring(CLOUD_MULTI_PV),
            Method = "GET",
            Headers = {
                Accept = "application/json",
                ["User-Agent"] = "Move Assist-Chess-Tester/1.0",
            },
        }, 6)
        if not Response then error(RequestError or "Cloud Eval request failed") end
        return Response
    end)

    if not Success then
        if tostring(Result):find("429", 1, true) then
            Configuration["Next Cloud Request"] = os.clock() + 60
            SetMultiPVStatus("RATE LIMITED · paused 60s", 0, 0, "none")
            return nil, "Cloud Eval rate limit; paused for 60s"
        end
        SetMultiPVStatus("request failed", 0, 0, "none")
        return nil, "Cloud Eval unavailable: " .. string.sub(tostring(Result), 1, 55)
    end
    if not Result or type(Result.Body) ~= "string" or Result.Body == "" then
        SetMultiPVStatus("empty server response", 0, 0, "none")
        return nil, "Cloud Eval unavailable"
    end

    local StatusCode = tonumber(Result.StatusCode)
    if StatusCode == 429 then
        Configuration["Next Cloud Request"] = os.clock() + 60
        SetMultiPVStatus("RATE LIMITED · paused 60s", 0, 0, "none")
        return nil, "Cloud Eval rate limit; paused for 60s"
    end
    if StatusCode and StatusCode ~= 200 then
        local Status = StatusCode == 404 and "POSITION NOT CACHED (404)"
            or ("HTTP " .. tostring(StatusCode))
        SetMultiPVStatus(Status, 0, 0, "none")
        return nil, "Position not cached (HTTP " .. tostring(StatusCode) .. ")"
    end

    local DecodedSuccess, Data = pcall(function()
        return HttpService:JSONDecode(Result.Body)
    end)
    if not DecodedSuccess or type(Data) ~= "table" or type(Data.pvs) ~= "table" then
        SetMultiPVStatus("response has no pvs array", 0, 0, "none")
        return nil, "No cached MultiPV lines"
    end

    local SideToMove = Fen:match("%s([wb])%s")
    if not SideToMove then
        SetMultiPVStatus("invalid FEN", 0, 0, "none")
        return nil, "Invalid FEN turn field"
    end
    local Perspective = SideToMove == "w" and 1 or -1
    local Candidates = {}
    local Lines = {}

    for Rank, Pv in ipairs(Data.pvs) do
        if type(Pv) == "table" and type(Pv.moves) == "string" then
            local FirstMove = GetUCI(Pv.moves:match("^(%S+)"))
            if FirstMove then
                local Cp = tonumber(Pv.cp)
                local Mate = tonumber(Pv.mate)
                local Line = {
                    Rank = Rank,
                    Move = FirstMove,
                    Pv = Pv.moves,
                    Cp = Cp,
                    ScorePawns = Cp ~= nil and ((Cp / 100) * Perspective) or nil,
                    Mate = Mate,
                }
                table.insert(Lines, Line)

                -- Candidate selectors compare pawn losses. Mate-only lines are still
                -- shown in the UI, but are not mixed into centipawn loss calculations.
                if Cp ~= nil then
                    table.insert(Candidates, {
                        Rank = Rank,
                        Move = FirstMove,
                        Score = (Cp / 100) * Perspective,
                        Pv = Pv.moves,
                        Cp = Cp,
                    })
                end
            end
        end
    end

    if #Lines < 1 then
        SetMultiPVStatus("no usable PV lines", 0, tonumber(Data.depth) or 0, "none")
        return nil, "No cached principal-variation lines"
    end

    table.sort(Candidates, function(A, B)
        return A.Score > B.Score
    end)

    local CloudData = {
        Candidates = Candidates,
        Lines = Lines,
        LineCount = #Lines,
        Depth = tonumber(Data.depth),
        KNodes = tonumber(Data.knodes),
        Fen = Fen,
        CacheKey = CacheKey,
    }
    RememberMultiPV(CacheKey, CloudData)
    SetMultiPVStatus("SERVER CACHE HIT", #Lines, CloudData.Depth,
        tostring(#Lines) .. " lines received")
    return CloudData
end

local function UpdateMultiPVMoveUsage(CloudData, StockfishMove, ChosenMove, MoveSource, CloudError)
    if not Configuration["Use MultiPV"] then
        SetMultiPVStatus("disabled", 0, 0, "not used")
        return
    end
    if not CloudData then
        local Existing = tostring(Configuration["MultiPV Status"] or "")
        if Existing == "waiting for first position" or Existing == "" then
            SetMultiPVStatus(CloudError or "no cached analysis", 0, 0, "not used")
        end
        return
    end

    local IsMultiPVChoice = MoveSource == "Inaccuracy"
        or MoveSource == "Draw Hunt"
        or MoveSource == "Levy Sacrifice"
        or MoveSource == "Zugzwang"
        or MoveSource == "Repetition"
        or MoveSource == "Grandmaster Council"
        or MoveSource == "SSB"
    local UsedLine = nil
    if IsMultiPVChoice and ChosenMove ~= StockfishMove then
        for _, Line in ipairs(CloudData.Lines or {}) do
            if Line.Move == ChosenMove then
                UsedLine = Line
                break
            end
        end
    end

    if UsedLine then
        local EvalText = UsedLine.Mate and ("mate " .. tostring(UsedLine.Mate))
            or (UsedLine.ScorePawns and string.format("%+.2f", UsedLine.ScorePawns) or "eval n/a")
        SetMultiPVStatus("SELECTED CACHED LINE #" .. tostring(UsedLine.Rank),
            CloudData.LineCount, CloudData.Depth,
            tostring(UsedLine.Move) .. " · " .. EvalText .. " · " .. tostring(MoveSource))
        return UsedLine
    else
        local BaselineMatched = false
        for _, Candidate in ipairs(CloudData.Candidates or {}) do
            if Candidate.Move == StockfishMove then
                BaselineMatched = true
                break
            end
        end
        local Reason
        if MoveSource == "Second Engine" then
            Reason = "local engine chosen; cached line not source"
        elseif ChosenMove == StockfishMove then
            Reason = BaselineMatched
                and "Stockfish best move retained"
                or "Stockfish move absent from cache; no safe loss baseline"
        else
            Reason = tostring(MoveSource) .. " move not in cache"
        end
        SetMultiPVStatus("cached lines available · none selected",
            CloudData.LineCount, CloudData.Depth, Reason)
        return nil
    end
end

local InaccuracyProfiles = {
    Mild = {MinLoss = 0.10, MaxLoss = 0.35},
    Balanced = {MinLoss = 0.25, MaxLoss = 0.65},
    Spicy = {MinLoss = 0.45, MaxLoss = 0.85},
    Loose = {MinLoss = 0.65, MaxLoss = 1.00},
    Wild = {MinLoss = 0.80, MaxLoss = 1.40},
    Beginner = {MinLoss = 0.90, MaxLoss = 2.10},
    Elite = {MinLoss = 0.08, MaxLoss = 0.22},
    Surgical = {MinLoss = 0.08, MaxLoss = 0.24},
    -- Bands below are approximate candidate-loss windows in pawns. They do not
    -- predict an exact game-site accuracy number; available legal alternatives
    -- and the opponent's replies determine which moves can safely be selected.
    Band70_78 = {MinLoss = 1.05, MaxLoss = 1.75},
    Band78_84 = {MinLoss = 0.78, MaxLoss = 1.35},
    Band84_90 = {MinLoss = 0.52, MaxLoss = 1.02},
    Band90_94 = {MinLoss = 0.28, MaxLoss = 0.72},
    Band96_98 = {MinLoss = 0.08, MaxLoss = 0.26},
    Band98_100 = {MinLoss = 0.02, MaxLoss = 0.12},
}

local function PieceValue(Piece)
    local Values = {p = 1, n = 3.1, b = 3.3, r = 5.0, q = 9.0, k = 100}
    return Values[tostring(Piece or "."):lower()] or 0
end

-- A sacrifice candidate must actually offer a valuable moved piece on an
-- opponent-attacked square. The move is still checked by a fresh Stockfish
-- reply search before Auto Play can submit it.
local function GetLevySacrificeInfo(Fen, Move)
    local State = ParsePositionFen(Fen)
    local Uci = GetUCI(Move)
    if not State or not Uci then
        return nil
    end

    local From = SquareToIndex(Uci:sub(1, 2))
    local To = SquareToIndex(Uci:sub(3, 4))
    if From == nil or To == nil then
        return nil
    end

    local Piece = State.Board[From]
    if not Piece or Piece == "." then
        return nil
    end
    local Kind = Piece:lower()
    if Kind ~= "q" and Kind ~= "r" and Kind ~= "b" and Kind ~= "n" then
        return nil
    end

    local NextFen = ApplyUciToFen(Fen, Uci)
    local NextState = NextFen and ParsePositionFen(NextFen)
    if not NextState or IsInCheck(NextState, State.Turn) then
        return nil
    end

    local Enemy = State.Turn == "w" and "b" or "w"
    if not IsSquareAttacked(NextState, To, Enemy) then
        return nil
    end

    -- A protected piece is not treated as a clear offered sacrifice. This keeps
    -- Levy's bias for real material offers rather than merely active piece moves.
    if IsSquareAttacked(NextState, To, State.Turn) then
        return nil
    end

    local Captured = State.Board[To]
    if Captured ~= "." and PieceValue(Piece) <= PieceValue(Captured) then
        return nil
    end

    local GivesCheck = IsInCheck(NextState, NextState.Turn)
    return {
        Kind = Kind == "q" and "QUEEN SACRIFICE" or "PIECE SACRIFICE",
        Piece = Kind,
        GivesCheck = GivesCheck,
        Value = PieceValue(Piece),
    }
end

local function FindBaselineCandidate(BaselineMove, CloudData)
    if not CloudData or type(CloudData.Candidates) ~= "table" then
        return nil
    end

    -- Stockfish and the cloud cache can disagree because they use different
    -- depths / stored analysis. Match our baseline wherever it appears in MultiPV,
    -- rather than requiring it to be the cloud's number-one line.
    for _, Candidate in ipairs(CloudData.Candidates) do
        if Candidate.Move == BaselineMove then
            return Candidate
        end
    end
    return nil
end

local function ChooseLevySacrifice(Fen, BaselineMove, CloudData)
    if Configuration["Play Style"] ~= "Levy" or not Configuration["Levy Sacrifices"] then
        return nil, nil, nil
    end

    -- If Stockfish itself recommends an offered queen / piece, preserve it.
    local BaselineInfo = GetLevySacrificeInfo(Fen, BaselineMove)
    if BaselineInfo then
        return BaselineMove, 0, "Stockfish's top move is a " .. BaselineInfo.Kind:lower()
    end

    local Baseline = FindBaselineCandidate(BaselineMove, CloudData)
    if not Baseline or type(CloudData.Candidates) ~= "table" then
        return nil, nil, "No cached sacrifice candidates"
    end

    local Choices = {}
    for _, Candidate in ipairs(CloudData.Candidates) do
        if Candidate.Move ~= BaselineMove then
            local Info = GetLevySacrificeInfo(Fen, Candidate.Move)
            if Info then
                local Loss = Baseline.Score - Candidate.Score
                local MaxLoss = Info.Piece == "q" and 0.40 or 0.55
                if Loss >= -0.05 and Loss <= MaxLoss then
                    local Preference = (Info.Piece == "q" and 5.0 or 3.0)
                        + (Info.GivesCheck and 1.25 or 0)
                        - math.max(0, Loss) * 4
                        + math.random() * 0.08
                    table.insert(Choices, {
                        Move = Candidate.Move,
                        Loss = math.max(0, Loss),
                        Info = Info,
                        Preference = Preference,
                    })
                end
            end
        end
    end

    if #Choices == 0 then
        return nil, nil, "No sound Levy-style sacrifice in cached lines"
    end

    table.sort(Choices, function(A, B)
        return A.Preference > B.Preference
    end)
    local Selected = Choices[1]
    return Selected.Move, Selected.Loss,
        "Levy-style " .. Selected.Info.Kind:lower()
end

local function ChooseGrandmasterCouncilMove(Fen, BaselineMove, CloudData)
    if Configuration["Play Style"] ~= "Grandmaster Council" or not CloudData
    or type(CloudData.Candidates) ~= "table" then
        return nil, nil, nil
    end

    local Baseline = FindBaselineCandidate(BaselineMove, CloudData)
    if not Baseline then
        Configuration["Council Status"] = "baseline absent from cached lines"
        return nil, nil, nil
    end

    local State = ParsePositionFen(Fen)
    if not State then return nil, nil, nil end
    local Pool = {}
    for _, Candidate in ipairs(CloudData.Candidates) do
        local Loss = Baseline.Score - Candidate.Score
        if Loss >= -0.03 and Loss <= 0.30 then
            local From = SquareToIndex(Candidate.Move:sub(1, 2))
            local To = SquareToIndex(Candidate.Move:sub(3, 4))
            local Piece = From and State.Board[From] or "."
            local Capture = To and State.Board[To] ~= "."
            local IsEP = From and To and IsEnPassantCapture(State, From, To) or false
            local GivesCheck = false
            local NextFen = ApplyUciToFen(Fen, Candidate.Move)
            local NextState = NextFen and ParsePositionFen(NextFen)
            if NextState then GivesCheck = IsInCheck(NextState, NextState.Turn) end
            local Sacrifice = GetLevySacrificeInfo(Fen, Candidate.Move)
            table.insert(Pool, {
                Move = Candidate.Move,
                Score = Candidate.Score,
                Loss = math.max(0, Loss),
                Capture = Capture or IsEP,
                Check = GivesCheck,
                Sacrifice = Sacrifice ~= nil,
                Piece = tostring(Piece):lower(),
                Votes = 0,
            })
        end
    end

    if #Pool == 0 then
        Configuration["Council Status"] = "no near-best cached candidates; Stockfish retained"
        return nil, nil, nil
    end

    -- 100 bounded ballots, not 100 independent full chess engines:
    -- 40 Levy tactical, 40 Mittens pressure, 10 Magnus precision, 10 Hikaru initiative.
    local Voters = {
        {Name="Levy", Count=40, Check=0.07, Capture=0.035, Sacrifice=0.11, LossWeight=1.10},
        {Name="Mittens", Count=40, Check=0.085, Capture=0.045, Sacrifice=0.045, LossWeight=0.90},
        {Name="Magnus", Count=10, Check=0.015, Capture=0.010, Sacrifice=0.000, LossWeight=1.80},
        {Name="Hikaru", Count=10, Check=0.095, Capture=0.040, Sacrifice=0.055, LossWeight=0.95},
    }

    for _, Voter in ipairs(Voters) do
        for _=1,Voter.Count do
            local Best, BestValue = nil, -math.huge
            for _, Candidate in ipairs(Pool) do
                local Value = Candidate.Score
                    - Candidate.Loss * Voter.LossWeight
                    + (Candidate.Check and Voter.Check or 0)
                    + (Candidate.Capture and Voter.Capture or 0)
                    + (Candidate.Sacrifice and Voter.Sacrifice or 0)
                if Value > BestValue then
                    Best, BestValue = Candidate, Value
                end
            end
            if Best then Best.Votes = Best.Votes + 1 end
        end
    end

    table.sort(Pool, function(A, B)
        if A.Votes ~= B.Votes then return A.Votes > B.Votes end
        return A.Score > B.Score
    end)
    local Winner = Pool[1]
    Configuration["Council Status"] = string.format(
        "100 ballots · %s votes · %d candidates · loss %.2fp",
        tostring(Winner.Votes), #Pool, Winner.Loss
    )
    if Winner.Move == BaselineMove then
        return nil, "100-vote council agreed with Stockfish's top line", 0
    end
    return Winner.Move, "100-vote Levy/Mittens/Magnus/Hikaru candidate council", Winner.Loss
end

--// Stockfish Strategic Brain (SSB) -----------------------------------------
-- SSB ranks only legal, scored candidates from the currently selected engine.
Configuration.StrategicBrain = (function()
local StrategicBrain = {}
-- It never invents a move and never overrides the selected engine's root move
-- without a deeper post-move verification search.
local function BuildLocalStrategicCandidates(Fen, RootResult)
    if type(SecondaryEngine.AnalyzeCandidates) ~= "function" then return nil, "local candidate analyzer unavailable" end
    local Touch = UserInputService.TouchEnabled
    local Ok, Report = pcall(function()
        return SecondaryEngine.AnalyzeCandidates(Fen, {
            MaxCandidates = 5, Depth = Touch and 2 or 3,
            NodeLimit = Touch and 2400 or 4200,
            TimeLimitMs = Touch and 90 or 140,
        })
    end)
    if not Ok or type(Report) ~= "table" or type(Report.Candidates) ~= "table" then
        return nil, "local candidate search failed"
    end
    local Candidates, Lines = {}, {}
    for Rank, Item in ipairs(Report.Candidates) do
        local Move = GetUCI(Item.Move)
        local Cp = tonumber(Item.ScoreCp)
        if Move and Cp and SecondaryEngine.IsLegalMove(Fen, Move) then
            local Candidate = {Rank=Rank,Move=Move,Score=Cp/100,Pv=Move,Cp=Cp}
            table.insert(Candidates,Candidate)
            table.insert(Lines,{Rank=Rank,Move=Move,Pv=Move,Cp=Cp,ScorePawns=Cp/100})
        end
    end
    local Found = false
    for _, Candidate in ipairs(Candidates) do
        if RootResult and Candidate.Move == RootResult.Move then Found = true end
    end
    if not Found and RootResult and RootResult.Move and tonumber(RootResult.ScorePawns) then
        local side = Fen:match("%s([wb])%s")
        local cp = tonumber(RootResult.ScorePawns) * 100
        local Candidate = {Rank=0,Move=RootResult.Move,Score=tonumber(RootResult.ScorePawns),Pv=RootResult.Continuation or RootResult.Move,Cp=cp}
        table.insert(Candidates,Candidate)
        table.insert(Lines,{Rank=0,Move=RootResult.Move,Pv=RootResult.Continuation or RootResult.Move,Cp=cp,ScorePawns=cp/100})
    end
    table.sort(Candidates,function(A,B) return A.Score > B.Score end)
    if #Candidates < 2 then return nil, "fewer than two scored local candidates" end
    return {Candidates=Candidates,Lines=Lines,LineCount=#Lines,Depth=Report.Depth,Fen=Fen,Source="Local RoBot candidate search"}
end

local function GetQueenTrapSignals(ChildFen, RootSide)
    local State = ParsePositionFen(ChildFen)
    if not State then return 0, 0, 0 end
    local EnemySide = RootSide == "w" and "b" or "w"
    local QueenSquare = nil
    local Queen = EnemySide == "w" and "Q" or "q"
    for Index=0,63 do if State.Board[Index] == Queen then QueenSquare=Index break end end
    if QueenSquare == nil then return 0, 0, 0 end
    local Attacked = IsSquareAttacked(State, QueenSquare, RootSide)
    local SafeEscapes, LegalQueenMoves = 0, 0
    local Ok, Moves = pcall(SecondaryEngine.GetLegalMoves, ChildFen)
    if Ok and type(Moves)=="table" then
        for _, Uci in ipairs(Moves) do
            local From = type(Uci)=="string" and SquareToIndex(Uci:sub(1,2)) or nil
            local To = type(Uci)=="string" and SquareToIndex(Uci:sub(3,4)) or nil
            if From == QueenSquare and To then
                LegalQueenMoves = LegalQueenMoves + 1
                if not IsSquareAttacked(State,To,RootSide) then SafeEscapes=SafeEscapes+1 end
            end
        end
    end
    local Trap = 0
    if Attacked and SafeEscapes == 0 then Trap = 1
    elseif Attacked and SafeEscapes == 1 then Trap = 0.65
    elseif Attacked and SafeEscapes <= 2 then Trap = 0.35 end
    return Trap, SafeEscapes, LegalQueenMoves
end

local function GetKingAttackSignals(State, RootSide)
    if not State then return 0, false end
    local Enemy = RootSide == "w" and "b" or "w"
    local King = Enemy == "w" and "K" or "k"
    local KingSquare = nil
    for Index=0,63 do if State.Board[Index]==King then KingSquare=Index break end end
    if not KingSquare then return 0,false end
    local RingPressure = 0
    local KR, KF = math.floor(KingSquare/8), KingSquare%8
    for DR=-1,1 do
        for DF=-1,1 do
            if DR~=0 or DF~=0 then
                local R,F=KR+DR,KF+DF
                if R>=0 and R<8 and F>=0 and F<8 and IsSquareAttacked(State,R*8+F,RootSide) then
                    RingPressure=RingPressure+1
                end
            end
        end
    end
    return RingPressure, IsInCheck(State,Enemy)
end

local function EvaluateStrategicCandidate(Fen, Move, RootSpecialists, RootSide, Weights)
    local ChildFen = ApplyUciToFen(Fen,Move)
    if not ChildFen or not SecondaryEngine.IsLegalMove(Fen,Move) then return nil end
    local State = ParsePositionFen(ChildFen)
    if not State then return nil end
    local Ok, Specialists = pcall(SecondaryEngine.EvaluateSpecialists,ChildFen)
    if not Ok or type(Specialists)~="table" then return nil end
    local Sign = RootSide=="w" and 1 or -1
    local PositionalDelta = ((tonumber(Specialists.Composite) or 0)
        - (tonumber(RootSpecialists and RootSpecialists.Composite) or 0))*Sign
    PositionalDelta = math.clamp(PositionalDelta,-180,180)
    local KingPressure, GivesCheck = GetKingAttackSignals(State,RootSide)
    local QueenTrap, QueenSafeEscapes, QueenLegalMoves = GetQueenTrapSignals(ChildFen,RootSide)
    local LegalCount = 30
    local MoveOK, Legal = pcall(SecondaryEngine.GetLegalMoves,ChildFen)
    if MoveOK and type(Legal)=="table" then LegalCount=#Legal end
    local Restriction = math.clamp((24-LegalCount)/18, -0.4, 1.0)
    local From, To = SquareToIndex(Move:sub(1,2)), SquareToIndex(Move:sub(3,4))
    local MovedPiece = From and ParsePositionFen(Fen).Board[From] or "."
    local Defended = To and IsSquareAttacked(State,To,RootSide) or false
    local ToRow, ToFile = To and math.floor(To/8) or 0, To and To%8 or 0
    local CenterBonus = (To and (ToRow>=2 and ToRow<=5 and ToFile>=2 and ToFile<=5)) and 1 or 0
    local Coordination = (Defended and 1 or 0) + CenterBonus*0.45 + math.min(1,KingPressure/4)*0.35
    local SacrificeInfo = GetLevySacrificeInfo(Fen,Move)
    local SacrificeNet = 0
    local SacrificeRisk = 0
    if SacrificeInfo then
        SacrificeRisk = tonumber(SacrificeInfo.Value) or 3
        local Compensation = (GivesCheck and 6 or 0) + KingPressure*2.2
            + QueenTrap*7 + math.max(0,PositionalDelta)*0.045 + math.max(0,24-LegalCount)*0.28
        SacrificeNet = Compensation - SacrificeRisk*2.1
    end
    local Initiative = (GivesCheck and 1 or 0) + math.min(1,KingPressure/4)
    local Conversion = math.max(0,PositionalDelta)*0.025 + (LegalCount<=12 and 0.35 or 0)
    local RawBonus = (PositionalDelta*0.045)*(Weights.Position or 1)
        + (KingPressure*2.0)*(Weights.Attack or 1)
        + (Initiative*3.5)*(Weights.Initiative or 1)
        + (QueenTrap*7.5)*(Weights.QueenTrap or 1)
        + (Restriction*4.0)*(Weights.Restriction or 1)
        + (Coordination*2.5)*(Weights.Coordination or 1)
        + (Conversion*3.0)*(Weights.Conversion or 1)
    if SacrificeInfo then
        if SacrificeNet >= 0 then
            RawBonus = RawBonus + math.min(5,SacrificeNet*0.55)*(Weights.Sacrifice or 0.5)
        else
            RawBonus = RawBonus - math.min(9,math.abs(SacrificeNet)*0.7)*(Weights.RiskAversion or 1)
        end
    end
    RawBonus = math.clamp(RawBonus,-18,18)
    return {
        Move=Move, ChildFen=ChildFen, BonusCp=RawBonus,
        Positional=PositionalDelta, KingPressure=KingPressure, GivesCheck=GivesCheck,
        QueenTrap=QueenTrap, QueenSafeEscapes=QueenSafeEscapes,
        QueenLegalMoves=QueenLegalMoves, OpponentLegalMoves=LegalCount,
        Coordination=Coordination, Sacrifice=SacrificeInfo~=nil,
        SacrificeNet=SacrificeNet, SacrificeRisk=SacrificeRisk,
        MovedPiece=MovedPiece,
    }
end

local function ApplyStrategicBrain(Fen, BaselineMove, CloudData, RootResult)
    if not Configuration["SSB Enabled"] then
        Configuration["SSB Last Status"]="disabled"
        return nil,nil,nil
    end
    if type(CloudData)~="table" or type(CloudData.Candidates)~="table" or #CloudData.Candidates<2 then
        Configuration["SSB Last Status"]="waiting · requires at least two scored candidates"
        return nil,nil,nil
    end
    local StyleName=Configuration["Play Style"] or "Balanced"
    local Style=PlayStyles[StyleName] or PlayStyles.Balanced
    local Weights=StyleName=="Balanced" and PlayStyles.Balanced.Weights or (Style.Weights or PlayStyles.Balanced.Weights)
    local BaseCandidate=FindBaselineCandidate(BaselineMove,CloudData)
    if not BaseCandidate or tonumber(BaseCandidate.Score)==nil then
        Configuration["SSB Last Status"]="baseline move absent from comparable candidate set"
        return nil,nil,"baseline move has no comparable candidate score"
    end
    local RootSpecialistsOK,RootSpecialists=pcall(SecondaryEngine.EvaluateSpecialists,Fen)
    if not RootSpecialistsOK or type(RootSpecialists)~="table" then
        Configuration["SSB Last Status"]="specialist evaluation unavailable"
        return nil,nil,nil
    end
    local RootSide=Fen:match("%s([wb])%s")
    if RootSide~="w" and RootSide~="b" then return nil,nil,nil end
    local MaxLoss=math.clamp(tonumber(Configuration["SSB Max Loss"]) or 0.18,0.05,0.35)
    local Pool={}
    for _,Candidate in ipairs(CloudData.Candidates) do
        local Move=GetUCI(Candidate.Move)
        local Score=tonumber(Candidate.Score)
        if Move and Score and SecondaryEngine.IsLegalMove(Fen,Move) then
            local Loss=tonumber(BaseCandidate.Score)-Score
            if Loss>=-0.03 and Loss<=MaxLoss then
                local Features=EvaluateStrategicCandidate(Fen,Move,RootSpecialists,RootSide,Weights)
                if Features then
                    Features.Score=Score
                    Features.Loss=math.max(0,Loss)
                    Features.Rank=Candidate.Rank
                    Features.Total=Score*100+Features.BonusCp
                    table.insert(Pool,Features)
                end
            end
        end
    end
    if #Pool==0 then
        Configuration["SSB Last Status"]="no legal scored candidates within loss cap"
        return nil,nil,nil
    end
    table.sort(Pool,function(A,B)
        if A.Total~=B.Total then return A.Total>B.Total end
        return A.Score>B.Score
    end)
    local Winner=Pool[1]
    local BaseTotal=nil
    for _,Item in ipairs(Pool) do if Item.Move==BaseCandidate.Move then BaseTotal=Item.Total break end end
    local UsefulSwitch=Winner.Move~=BaselineMove and (BaseTotal==nil or Winner.Total>BaseTotal+0.35)
    Configuration["SSB Last Features"]={Move=Winner.Move,BonusCp=Winner.BonusCp,Loss=Winner.Loss,
        QueenTrap=Winner.QueenTrap,QueenSafeEscapes=Winner.QueenSafeEscapes,
        KingPressure=Winner.KingPressure,Positional=Winner.Positional,
        OpponentLegalMoves=Winner.OpponentLegalMoves,Sacrifice=Winner.Sacrifice,
        SacrificeNet=Winner.SacrificeNet,Style=StyleName}
    Configuration["SSB Last Status"]=string.format("%s · %d candidates · %s +%.1fcp · loss %.2f",
        UsefulSwitch and "candidate selected for verification" or "engine move retained",
        #Pool,StyleName,Winner.BonusCp,Winner.Loss)
    if not UsefulSwitch then return nil,Winner,"style ranking agrees with engine or offers no meaningful gain" end
    return Winner.Move,Winner,Configuration["SSB Last Status"]
end

local function VerifyStrategicMove(Fen,Move,ReferenceResult,EngineMode,AllowedLoss)
    local ChildFen=ApplyUciToFen(Fen,Move)
    if not ChildFen or not SecondaryEngine.IsLegalMove(Fen,Move) then
        return false,"SSB move failed legal replay"
    end
    local RootTurn=Fen:match("%s([wb])%s")
    local RootSign=RootTurn=="w" and 1 or -1
    local Before=tonumber(ReferenceResult and ReferenceResult.Evaluation)
    local AfterRoot=nil
    local Mate=nil
    local AuditDescription=""
    if EngineMode=="Stockfish" then
        local Reply,Err=Configuration.Best_Move(ChildFen)
        if not Reply then return false,"deeper Stockfish verification unavailable: "..tostring(Err) end
        if not SecondaryEngine.IsLegalMove(ChildFen,Reply.Move) then return false,"deeper Stockfish reply was illegal" end
        Mate=tonumber(Reply.Mate)
        if Mate and Mate*RootSign<0 then return false,"deeper Stockfish search found a forced mate against the mover" end
        if tonumber(Reply.Evaluation)==nil then return false,"deeper Stockfish reply had no comparable evaluation" end
        AfterRoot=tonumber(Reply.Evaluation)*RootSign
        AuditDescription="deeper Stockfish reply search"
    else
        local Touch=UserInputService.TouchEnabled
        local Audit,Err=RunSecondEngine(ChildFen,Touch and 3 or 4,Touch and 6000 or 10000,Touch and 150 or 240,true)
        if not Audit or tonumber(Audit.ScorePawns)==nil or (tonumber(Audit.Depth) or 0)<1 then
            return false,"deeper local verification unavailable: "..tostring(Err)
        end
        AfterRoot=-tonumber(Audit.ScorePawns)
        AuditDescription="deeper local reply search"
    end
    if Before==nil then return false,"root evaluation missing; cannot compare continuation" end
    local BeforeRoot=Before*RootSign
    local Drop=BeforeRoot-AfterRoot
    local Limit=math.max(0.12,tonumber(AllowedLoss) or 0.22)
    if Drop>Limit then
        return false,string.format("%s rejected · reply loss %.2f exceeds %.2f",AuditDescription,Drop,Limit)
    end
    return true,string.format("%s passed · reply loss %.2f",AuditDescription,math.max(0,Drop)),{EvaluationDrop=Drop,Mate=Mate}
end

StrategicBrain.BuildLocalStrategicCandidates = BuildLocalStrategicCandidates
StrategicBrain.Apply = ApplyStrategicBrain
StrategicBrain.Verify = VerifyStrategicMove
return StrategicBrain
end)()

Configuration.InaccuracyBrain = (function()
local function CandidateLinesMatch(BaselineMove, CloudData)
    return FindBaselineCandidate(BaselineMove, CloudData) ~= nil
end

-- MultiPV is a cache, not a live search: many exact positions have no stored
-- lines. This fallback builds only legal moves and compares bounded opponent
-- reply searches, so the inaccuracy option still works on cache misses/offline.
local function ChooseLocalInaccuracy(Fen, BaselineMove, Session, Result)
    if type(SecondaryEngine) ~= "table"
    or type(SecondaryEngine.GetLegalMoves) ~= "function"
    or type(SecondaryEngine.EvaluatePosition) ~= "function"
    or type(SecondaryEngine.Analyze) ~= "function" then
        return nil, nil, "local legal-move evaluator unavailable"
    end

    local ProfileName = Configuration["Active Inaccuracy Profile"] or "Balanced"
    local Profile = InaccuracyProfiles[ProfileName] or InaccuracyProfiles.Balanced
    local CurrentState = ParsePositionFen(Fen)
    local BaselineNextFen = ApplyUciToFen(Fen, BaselineMove)
    if not CurrentState or not BaselineNextFen then
        return nil, nil, "baseline could not be replayed locally"
    end

    local LegalMoves = SecondaryEngine.GetLegalMoves(Fen)
    if type(LegalMoves) ~= "table" or #LegalMoves < 2 then
        return nil, nil, "no legal alternatives generated"
    end

    local SideToMove = Fen:match("%s([wb])%s")
    local WhiteEvaluation = tonumber(Result and Result.Evaluation)
    local BotEvaluation = WhiteEvaluation ~= nil
        and WhiteEvaluation * (SideToMove == "w" and 1 or -1) or 0
    local AvoidRepeatedCandidates = Configuration["Repetition Strategy"] and BotEvaluation >= 1.00
    local RepetitionHistory = AvoidRepeatedCandidates
        and BuildHistoryPositionCounts(Session, Fen) or nil

    local function QuickReplyScore(ChildFen, NodeLimit, TimeLimitMs)
        local Ok, Analysis = pcall(function()
            return SecondaryEngine.Analyze(ChildFen, {
                Depth = 2,
                NodeLimit = NodeLimit,
                TimeLimitMs = TimeLimitMs,
            })
        end)
        if Ok and type(Analysis) == "table" then
            local Score = tonumber(Analysis.ScorePawns)
            if Score ~= nil then
                -- Child side is the opponent; negate into our root perspective.
                -- Keep mate scores: a forced mate for either side must never be
                -- mistaken for an ordinary inaccuracy band.
                return -Score, Analysis
            end
        end
        local Static = SecondaryEngine.EvaluatePosition(ChildFen)
        return type(Static) == "number" and -Static or nil, nil
    end

    local BaselineScore = QuickReplyScore(BaselineNextFen, 1500, 32)
    if BaselineScore == nil then
        return nil, nil, "local baseline reply evaluation failed"
    end
    local BaselineStatic = SecondaryEngine.EvaluatePosition(BaselineNextFen)
    if type(BaselineStatic) ~= "number" then
        BaselineStatic = -BaselineScore
    end
    local BaselineStaticRootScore = -BaselineStatic

    local PreCandidates = {}
    for _, Move in ipairs(LegalMoves) do
        if Move ~= BaselineMove and SecondaryEngine.IsLegalMove(Fen, Move) then
            local NextFen = ApplyUciToFen(Fen, Move)
            local NextState = NextFen and ParsePositionFen(NextFen)
            if NextFen and NextState and not IsInCheck(NextState, CurrentState.Turn) then
                local Static = SecondaryEngine.EvaluatePosition(NextFen)
                if type(Static) == "number" then
                    local StaticRootScore = -Static
                    local StaticLoss = BaselineStaticRootScore - StaticRootScore
                    if StaticLoss >= -0.20 and StaticLoss <= math.max(1.25, Profile.MaxLoss * 3.0) then
                        table.insert(PreCandidates, {
                            Move = Move,
                            Fen = NextFen,
                            State = NextState,
                            StaticLoss = StaticLoss,
                        })
                    end
                end
            end
        end
    end

    if #PreCandidates == 0 then
        return nil, nil, "no safe local alternatives near the selected loss band"
    end

    local TargetLoss = (Profile.MinLoss + Profile.MaxLoss) * 0.5
    table.sort(PreCandidates, function(A, B)
        local ADistance = math.abs(A.StaticLoss - TargetLoss)
        local BDistance = math.abs(B.StaticLoss - TargetLoss)
        if ADistance == BDistance then return A.StaticLoss < B.StaticLoss end
        return ADistance < BDistance
    end)

    local Eligible = {}
    local EvaluatedCandidates = {}
    local SearchCount = math.min(7, #PreCandidates)
    local Style = PlayStyles[Configuration["Play Style"] or "Magnus"] or PlayStyles.Magnus
    local Bias = Style.Bias or "steady"

    for Index = 1, SearchCount do
        local Candidate = PreCandidates[Index]
        local CandidateScore, Reply = QuickReplyScore(Candidate.Fen, 1100, 24)
        if CandidateScore ~= nil then
            local Loss = BaselineScore - CandidateScore
            Candidate.SearchScore = CandidateScore
            Candidate.Reply = Reply
            Candidate.Loss = Loss
            table.insert(EvaluatedCandidates, Candidate)
            local Pv = Candidate.Move
            if Reply and type(Reply.PV) == "table" and #Reply.PV > 0 then
                Pv = Pv .. " " .. table.concat(Reply.PV, " ")
            end
            local AvoidsThirdOccurrence = not AvoidRepeatedCandidates
                or not PvReachesThreefold(Fen, Pv, RepetitionHistory)

            if AvoidsThirdOccurrence and Loss >= Profile.MinLoss and Loss <= Profile.MaxLoss then
                local From = SquareToIndex(Candidate.Move:sub(1, 2))
                local To = SquareToIndex(Candidate.Move:sub(3, 4))
                local TargetPiece = To and CurrentState.Board[To] or "."
                local IsCapture = TargetPiece ~= "."
                    or (From ~= nil and To ~= nil and IsEnPassantCapture(CurrentState, From, To))
                local GivesCheck = IsInCheck(Candidate.State, Candidate.State.Turn)
                local Preference = math.random() * 0.06 - Loss * 0.15
                if Bias == "attacking" then
                    Preference = Preference + (GivesCheck and 0.18 or 0)
                        + (IsCapture and 0.08 or 0)
                elseif Bias == "counterplay" then
                    Preference = Preference + (GivesCheck and 0.12 or 0)
                        + (IsCapture and 0.05 or 0)
                elseif Bias == "chaotic" or Bias == "weak" then
                    Preference = Preference + Loss * 0.45
                elseif Bias == "positional" then
                    Preference = Preference - Loss * 0.35
                end
                table.insert(Eligible, {
                    Move = Candidate.Move,
                    Loss = Loss,
                    Preference = Preference,
                })
            end
        end
    end

    if #Eligible == 0 then
        return nil, nil, "no locally searched alternative fit the safe inaccuracy window"
    end
    table.sort(Eligible, function(A, B) return A.Preference > B.Preference end)
    local Pick = Eligible[math.random(1, math.min(3, #Eligible))]
    SetMultiPVStatus("LOCAL INACCURACY CANDIDATES", 0, 0,
        tostring(#Eligible) .. " legal alternatives · bounded RoBot reply search")
    return Pick.Move, Pick.Loss, "RoBot local reply search · controlled weaker candidate"
end

-- Humanization occasionally selects a tiny, plausible quiet-move imperfection.
-- It never invents a move: candidates must be legal, keep both kings safe,
-- avoid captures/checks/promotions/castling, and pass a bounded reply search.
local function ChooseHumanizedSlip(Fen, BaselineMove)
    if type(SecondaryEngine) ~= "table"
    or type(SecondaryEngine.GetLegalMoves) ~= "function"
    or type(SecondaryEngine.IsLegalMove) ~= "function"
    or type(SecondaryEngine.EvaluatePosition) ~= "function"
    or type(SecondaryEngine.Analyze) ~= "function" then
        return nil, nil, "RoBot local evaluator unavailable"
    end

    local CurrentState = ParsePositionFen(Fen)
    local BaselineNextFen = ApplyUciToFen(Fen, BaselineMove)
    if not CurrentState or not BaselineNextFen
    or not SecondaryEngine.IsLegalMove(Fen, BaselineMove) then
        return nil, nil, "baseline position could not be validated"
    end

    local function ReplyScore(ChildFen, NodeLimit, TimeLimitMs)
        local Ok, Analysis = pcall(function()
            return SecondaryEngine.Analyze(ChildFen, {
                Depth = 2,
                NodeLimit = NodeLimit,
                TimeLimitMs = TimeLimitMs,
            })
        end)
        if Ok and type(Analysis) == "table" then
            if Analysis.Mate ~= nil then
                return nil, Analysis
            end
            if tonumber(Analysis.ScorePawns) ~= nil then
                return -tonumber(Analysis.ScorePawns), Analysis
            end
        end
        return nil, nil
    end

    local BaselineScore, BaselineReply = ReplyScore(BaselineNextFen, 2000, 36)
    if BaselineScore == nil or BaselineReply == nil or BaselineReply.Mate ~= nil then
        return nil, nil, "baseline reply search unavailable"
    end
    local BaselineStatic = SecondaryEngine.EvaluatePosition(BaselineNextFen)
    if type(BaselineStatic) ~= "number" then
        return nil, nil, "baseline static score unavailable"
    end
    local BaselineStaticRoot = -BaselineStatic

    local LegalMoves = SecondaryEngine.GetLegalMoves(Fen)
    if type(LegalMoves) ~= "table" or #LegalMoves < 2 then
        return nil, nil, "no legal alternatives"
    end

    local PreCandidates = {}
    for _, Move in ipairs(LegalMoves) do
        if type(Move) == "string" and #Move == 4 and Move ~= BaselineMove
        and SecondaryEngine.IsLegalMove(Fen, Move) then
            local From = SquareToIndex(Move:sub(1, 2))
            local To = SquareToIndex(Move:sub(3, 4))
            local MovingPiece = From and CurrentState.Board[From] or "."
            local TargetPiece = To and CurrentState.Board[To] or "?"
            local IsEnPassant = From ~= nil and To ~= nil
                and IsEnPassantCapture(CurrentState, From, To)
            local IsCastle = string.lower(MovingPiece) == "k"
                and math.abs((To or 0) - (From or 0)) == 2

            -- Quiet pawn and non-king piece moves can look human; captures,
            -- king moves, castling and promotions are outside this feature.
            if MovingPiece ~= "." and string.lower(MovingPiece) ~= "k"
            and TargetPiece == "." and not IsEnPassant and not IsCastle then
                local NextFen = ApplyUciToFen(Fen, Move)
                local NextState = NextFen and ParsePositionFen(NextFen)
                if NextFen and NextState
                and not IsInCheck(NextState, CurrentState.Turn)
                and not IsInCheck(NextState, NextState.Turn) then
                    local Static = SecondaryEngine.EvaluatePosition(NextFen)
                    if type(Static) == "number" then
                        local StaticRoot = -Static
                        local RoughLoss = BaselineStaticRoot - StaticRoot
                        if RoughLoss >= -0.02 and RoughLoss <= 0.32 then
                            local PieceName = ({p="pawn", n="knight", b="bishop", r="rook", q="queen"})[
                                string.lower(MovingPiece)
                            ] or "piece"
                            table.insert(PreCandidates, {
                                Move = Move,
                                Fen = NextFen,
                                RoughLoss = RoughLoss,
                                PieceName = PieceName,
                            })
                        end
                    end
                end
            end
        end
    end

    if #PreCandidates == 0 then
        return nil, nil, "no quiet move fits the humanized-slip window"
    end

    table.sort(PreCandidates, function(A, B)
        return math.abs(A.RoughLoss - 0.11) < math.abs(B.RoughLoss - 0.11)
    end)

    local Eligible = {}
    for Index = 1, math.min(6, #PreCandidates) do
        local Candidate = PreCandidates[Index]
        local Score, Reply = ReplyScore(Candidate.Fen, 1500, 30)
        if Score ~= nil and Reply ~= nil and Reply.Mate == nil then
            local Loss = BaselineScore - Score
            if Loss >= 0.04 and Loss <= 0.24 then
                table.insert(Eligible, {
                    Move = Candidate.Move,
                    Loss = Loss,
                    PieceName = Candidate.PieceName,
                    Preference = -math.abs(Loss - 0.11) + math.random() * 0.035,
                })
            end
        end
    end

    if #Eligible == 0 then
        return nil, nil, "no quiet move passed the subtle-loss window"
    end
    table.sort(Eligible, function(A, B) return A.Preference > B.Preference end)
    local Pick = Eligible[math.random(1, math.min(3, #Eligible))]
    return Pick.Move, Pick.Loss,
        string.format("humanized quiet %s slip · locally verified (-%.2f pawns)", Pick.PieceName, Pick.Loss)
end

-- Context-aware showmanship: deliberate imperfections are selected from legal,
-- position-scored candidates. This is a match-style state machine, not random UCI noise.
local function SetShowmanshipStatus(Message)
    Configuration["Showmanship Status"] = tostring(Message or "waiting")
    if ShowmanshipStatusLabel then ShowmanshipStatusLabel.Text = Configuration["Showmanship Status"] end
end

local function ShowmanshipPly(Fen)
    local Fields = {}
    for Token in string.gmatch(tostring(Fen or ""), "%S+") do
        Fields[#Fields+1] = Token
        if #Fields >= 6 then break end
    end
    local Turn = Fields[2]
    local Fullmove = tonumber(Fields[6]) or 1
    return math.max(0, (Fullmove - 1) * 2 + (Turn == "b" and 1 or 0)), Fullmove
end

local function GetShowmanshipState(Session)
    local State = Configuration["Showmanship State"]
    if type(State) ~= "table" or State.Session ~= Session then
        State = {
            Session = Session, MistakesUsed = 0, BlundersUsed = 0,
            LastMistakePly = -100, RecoveryUntilPly = -1,
            Applied = 0, Rejected = 0, LastEvent = "none",
        }
        Configuration["Showmanship State"] = State
    end
    return State
end

local function IsOwnCriticalPieceUnderPressure(State, Side)
    local Enemy = Side == "w" and "b" or "w"
    local Pressured = {}
    for Square = 0, 63 do
        local Piece = State.Board[Square]
        if Piece ~= "." and (Side == "w" and Piece == Piece:upper() or Side == "b" and Piece == Piece:lower()) then
            local Kind = Piece:lower()
            if Kind == "q" or Kind == "r" or Kind == "b" or Kind == "n" then
                if IsSquareAttacked(State, Square, Enemy) then
                    local Defended = IsSquareAttacked(State, Square, Side)
                    Pressured[#Pressured + 1] = {Square=Square, Kind=Kind, Defended=Defended}
                    -- Do not add an intentional error while a queen/rook is under
                    -- direct attack, or while a minor piece is hanging undefended.
                    if Kind == "q" or Kind == "r" or not Defended then
                        return true, Pressured
                    end
                end
            end
        end
    end
    return false, Pressured
end

local function ShowmanshipCandidateShape(Fen, Move, EventClass)
    local State = ParsePositionFen(Fen)
    local Uci = GetUCI(Move)
    if not State or not Uci or not SecondaryEngine.IsLegalMove(Fen, Uci) then return nil end
    local From, To = SquareToIndex(Uci:sub(1,2)), SquareToIndex(Uci:sub(3,4))
    if From == nil or To == nil then return nil end
    local Piece = State.Board[From]
    local Target = State.Board[To]
    if Piece == "." or Piece:lower() == "k" or Piece:lower() == "q" then return nil end
    if Uci:len() > 4 or Target ~= "." or IsEnPassantCapture(State, From, To) then return nil end
    if IsSquareAttacked(State, From, State.Turn == "w" and "b" or "w") then
        return nil -- no intentional error when the moving piece is already under attack
    end

    local NextFen = ApplyUciToFen(Fen, Uci)
    local NextState = NextFen and ParsePositionFen(NextFen)
    if not NextState or IsInCheck(NextState, State.Turn) or IsInCheck(NextState, NextState.Turn) then
        return nil
    end
    local Enemy = State.Turn == "w" and "b" or "w"
    local LooseMinor = 0
    local LooseRook = 0
    for Square = 0, 63 do
        local OwnPiece = NextState.Board[Square]
        local IsOwn = OwnPiece ~= "." and (State.Turn == "w" and OwnPiece == OwnPiece:upper() or State.Turn == "b" and OwnPiece == OwnPiece:lower())
        if IsOwn then
            local Kind = OwnPiece:lower()
            if Kind == "q" and IsSquareAttacked(NextState, Square, Enemy) then
                return nil -- never manufacture a queen being attacked
            elseif (Kind == "n" or Kind == "b") and IsSquareAttacked(NextState, Square, Enemy)
                and not IsSquareAttacked(NextState, Square, State.Turn) then
                LooseMinor = LooseMinor + 1
            elseif Kind == "r" and IsSquareAttacked(NextState, Square, Enemy)
                and not IsSquareAttacked(NextState, Square, State.Turn) then
                LooseRook = LooseRook + 1
            end
        end
    end
    if LooseMinor + LooseRook > 1 then return nil end
    if EventClass ~= "Blunder" and (LooseMinor + LooseRook) > 0 then return nil end
    if EventClass == "Blunder" and LooseRook > 0 then return nil end -- cap theatrical blunders at a minor piece, never a rook/queen

    local FromFile, FromRank = From % 8, math.floor(From / 8)
    local ToFile, ToRank = To % 8, math.floor(To / 8)
    local function CenterValue(File, Rank)
        return 1 - (math.abs(File - 3.5) + math.abs(Rank - 3.5)) / 7
    end
    local CenterGain = CenterValue(ToFile, ToRank) - CenterValue(FromFile, FromRank)
    local Development = (Piece:lower() == "n" or Piece:lower() == "b") and (ToRank ~= FromRank) and 0.12 or 0
    local Plausibility = CenterGain * 0.55 + Development
    return {
        Move=Uci, Fen=NextFen, State=NextState, Piece=Piece:lower(),
        LooseMinor=LooseMinor, LooseRook=LooseRook,
        Plausibility=Plausibility,
    }
end

local function ChooseShowmanshipMove(Fen, BaselineMove, CloudData, Session, Result)
    if Configuration["Showmanship Mode"] ~= true or Result and Result.Mate ~= nil then
        return nil, nil, nil, nil
    end
    local CurrentState = ParsePositionFen(Fen)
    if not CurrentState or IsInCheck(CurrentState, CurrentState.Turn) then
        SetShowmanshipStatus("held · king is in check or position unavailable")
        return nil, nil, nil, nil
    end
    local Pressured = IsOwnCriticalPieceUnderPressure(CurrentState, CurrentState.Turn)
    if Pressured then
        SetShowmanshipStatus("held · an important piece is already under attack")
        return nil, nil, nil, nil
    end

    local State = GetShowmanshipState(Session)
    local Ply, Fullmove = ShowmanshipPly(Fen)
    if Fullmove < 9 then
        SetShowmanshipStatus("opening phase · playing normally")
        return nil, nil, nil, nil
    end
    if State.MistakesUsed >= 3 or Ply < (tonumber(State.RecoveryUntilPly) or -1) then
        SetShowmanshipStatus("recovery phase · strongest line retained")
        return nil, nil, nil, nil
    end
    if Ply - (tonumber(State.LastMistakePly) or -100) < 4 then
        SetShowmanshipStatus("cooldown · avoiding consecutive errors")
        return nil, nil, nil, nil
    end

    local Side = CurrentState.Turn
    local Perspective = Side == "w" and 1 or -1
    local Evaluation = tonumber(Result and Result.Evaluation)
    local RootEval = Evaluation and Evaluation * Perspective or nil
    if RootEval ~= nil and RootEval < -0.35 then
        SetShowmanshipStatus("comeback phase · no intentional weakening while behind")
        return nil, nil, nil, nil
    end
    if RootEval ~= nil and RootEval > 4.5 then
        SetShowmanshipStatus("winning position protected · no high-risk blunder")
        return nil, nil, nil, nil
    end

    local Trigger = math.clamp(tonumber(Configuration["Showmanship Trigger"]) or 34, 0, 100)
    local ContextFactor = 1.0
    if Fullmove >= 18 then ContextFactor = ContextFactor + 0.12 end
    if RootEval and RootEval >= 0.45 and RootEval <= 2.5 then ContextFactor = ContextFactor + 0.12 end
    local OppStats = Configuration["Opponent Model Stats"] or {}
    if (tonumber(OppStats.Samples) or 0) >= 4 and (tonumber(OppStats.Quality) or 0.5) >= 0.78 then
        ContextFactor = ContextFactor - 0.10 -- avoid gifting too much to a strong opponent
    end
    Trigger = math.clamp(math.floor(Trigger * ContextFactor + 0.5), 0, 72)
    if Trigger <= 0 or math.random(1,100) > Trigger then
        SetShowmanshipStatus(string.format("natural play · trigger %d%%, no event this turn", Trigger))
        return nil, nil, nil, nil
    end

    local EventClass = "Inaccuracy"
    local CanBlunder = State.BlundersUsed < 1 and State.MistakesUsed < 2
        and Fullmove >= 15 and (RootEval == nil or RootEval >= 0.65)
    if CanBlunder and math.random(1,100) <= math.clamp(math.floor(Trigger * 0.22), 2, 22) then
        EventClass = "Blunder"
    elseif State.MistakesUsed >= 1 and Fullmove >= 12 and math.random(1,100) <= 28 then
        EventClass = "Mistake"
    end

    local MinLoss, MaxLoss, TargetLoss
    if EventClass == "Blunder" then
        MinLoss, MaxLoss, TargetLoss = 1.15, 2.10, 1.48
    elseif EventClass == "Mistake" then
        MinLoss, MaxLoss, TargetLoss = 0.68, 1.12, 0.86
    else
        MinLoss, MaxLoss, TargetLoss = 0.28, 0.68, 0.43
    end

    local Candidates = {}
    local Baseline = CloudData and FindBaselineCandidate(BaselineMove, CloudData) or nil
    if Baseline and tonumber(Baseline.Score) ~= nil and type(CloudData.Candidates) == "table" then
        for _, Candidate in ipairs(CloudData.Candidates) do
            local Move = GetUCI(Candidate.Move)
            local Score = tonumber(Candidate.Score)
            local Loss = Score and (tonumber(Baseline.Score) - Score) or nil
            if Move and Move ~= BaselineMove and Loss and Loss >= MinLoss and Loss <= MaxLoss
                and Candidate.Mate == nil then
                local Shape = ShowmanshipCandidateShape(Fen, Move, EventClass)
                if Shape then
                    Shape.Loss = Loss
                    Candidates[#Candidates+1] = Shape
                end
            end
        end
    end

    -- If the provider cache does not contain a suitable candidate, perform a
    -- bounded local reply search over legal quiet moves. Candidate scoring is
    -- based on the opponent's best reply, not a random move or static noise.
    if #Candidates == 0 and type(SecondaryEngine) == "table"
        and type(SecondaryEngine.GetLegalMoves) == "function"
        and type(SecondaryEngine.Analyze) == "function" then
        local BaselineFen = ApplyUciToFen(Fen, BaselineMove)
        local function ReplyScore(ChildFen)
            local Ok, Analysis = pcall(function()
                return SecondaryEngine.Analyze(ChildFen, {Depth=2,NodeLimit=2200,TimeLimitMs=42})
            end)
            if Ok and type(Analysis) == "table" and Analysis.Mate == nil
                and Analysis.HasForcedMate ~= true and Analysis.IsCheckmate ~= true and Analysis.IsDraw ~= true
                and tonumber(Analysis.ScorePawns) ~= nil then
                return -tonumber(Analysis.ScorePawns), Analysis
            end
            return nil, nil
        end
        local BaselineScore = BaselineFen and ReplyScore(BaselineFen) or nil
        local Legal = SecondaryEngine.GetLegalMoves(Fen)
        local Pre = {}
        if BaselineScore and type(Legal) == "table" then
            for _, Move in ipairs(Legal) do
                if Move ~= BaselineMove then
                    local Shape = ShowmanshipCandidateShape(Fen, Move, EventClass)
                    if Shape then
                        local Static = SecondaryEngine.EvaluatePosition(Shape.Fen)
                        if type(Static) == "number" then
                            local RoughLoss = BaselineScore - (-Static)
                            if RoughLoss >= MinLoss - 0.45 and RoughLoss <= MaxLoss + 0.55 then
                                Shape.RoughLoss = RoughLoss
                                Pre[#Pre+1] = Shape
                            end
                        end
                    end
                end
            end
            table.sort(Pre, function(A,B)
                return math.abs((A.RoughLoss or 99)-TargetLoss) < math.abs((B.RoughLoss or 99)-TargetLoss)
            end)
            for Index=1,math.min(8,#Pre) do
                local Shape=Pre[Index]
                local Score, Reply=ReplyScore(Shape.Fen)
                if Score and Reply and Reply.Mate==nil
                    and Reply.HasForcedMate~=true and Reply.IsCheckmate~=true and Reply.IsDraw~=true then
                    Shape.Loss=BaselineScore-Score
                    if Shape.Loss>=MinLoss and Shape.Loss<=MaxLoss then
                        Candidates[#Candidates+1]=Shape
                    end
                end
            end
        end
    end

    if #Candidates == 0 then
        SetShowmanshipStatus("eligible event skipped · no legal candidate in the measured loss window")
        return nil, nil, nil, nil
    end

    for _, Candidate in ipairs(Candidates) do
        local Distance = math.abs(Candidate.Loss - TargetLoss)
        local SafetyPenalty = (Candidate.LooseMinor or 0) * 0.22 + (Candidate.LooseRook or 0) * 0.40
        Candidate.Preference = -Distance * 2.2 + (Candidate.Plausibility or 0) * 0.65 - SafetyPenalty
        if EventClass == "Blunder" and (Candidate.LooseMinor or 0) == 1 then
            Candidate.Preference = Candidate.Preference + 0.32 -- a single minor-piece oversight reads as a tactical miss
        end
    end
    table.sort(Candidates, function(A,B) return A.Preference > B.Preference end)
    local Pick = Candidates[1]
    SetShowmanshipStatus(string.format(
        "%s planned · %.2f pawn eval loss · king safe · no queen/rook under attack before move",
        EventClass, Pick.Loss))
    Configuration["Showmanship Last Event"] = EventClass .. " · " .. Pick.Move
    return Pick.Move, Pick.Loss,
        string.format("contextual %s · quiet move with evaluated reply loss %.2f", string.lower(EventClass), Pick.Loss),
        EventClass
end

local function RecordShowmanshipApplied(Pending)
    if type(Pending) ~= "table" or not Pending.ShowmanshipClass then return false end
    local State = GetShowmanshipState(Configuration["Last Session"])
    local Ply = ShowmanshipPly(Pending.Fen)
    State.MistakesUsed = (tonumber(State.MistakesUsed) or 0) + 1
    State.Applied = (tonumber(State.Applied) or 0) + 1
    State.LastMistakePly = Ply
    State.LastEvent = Pending.ShowmanshipClass .. " · " .. tostring(Pending.Uci or "")
    State.RecoveryUntilPly = Ply + 5 -- play cleanly for the next two of our turns
    if Pending.ShowmanshipClass == "Blunder" then
        State.BlundersUsed = (tonumber(State.BlundersUsed) or 0) + 1
    end
    SetShowmanshipStatus("applied " .. Pending.ShowmanshipClass .. " · recovery phase next")
    return true
end

local function ChooseInaccuracy(Fen, BaselineMove, CloudData, Session, Result)
    local Baseline = CloudData and FindBaselineCandidate(BaselineMove, CloudData) or nil
    if not Baseline then
        return ChooseLocalInaccuracy(Fen, BaselineMove, Session, Result)
    end

    local Candidates = CloudData.Candidates
    local CurrentState = ParsePositionFen(Fen)
    local BestScore = Baseline.Score
    local ProfileName = Configuration["Active Inaccuracy Profile"] or "Balanced"
    local Profile = InaccuracyProfiles[ProfileName] or InaccuracyProfiles.Balanced
    local Eligible = {}
    local SideToMove = Fen:match("%s([wb])%s")
    local WhiteEvaluation = tonumber(Result and Result.Evaluation)
    local BotEvaluation = WhiteEvaluation ~= nil
        and WhiteEvaluation * (SideToMove == "w" and 1 or -1) or BestScore
    local AvoidRepeatedCandidates = Configuration["Repetition Strategy"] and BotEvaluation >= 1.00
    local RepetitionHistory = AvoidRepeatedCandidates
        and BuildHistoryPositionCounts(Session, Fen) or nil

    for _, Candidate in ipairs(Candidates) do
        if Candidate.Move ~= BaselineMove then
            local Loss = BestScore - Candidate.Score
            local CandidatePosition = ApplyUciToFen(Fen, Candidate.Move)
            local CandidateState = CandidatePosition and ParsePositionFen(CandidatePosition)
            -- Replay candidates before accepting them. For en passant this removes
            -- the captured pawn first, then the king-safety test catches pinned
            -- pawns whose capture would expose their king to a rook/bishop/queen.
            local LeavesKingSafe = CurrentState ~= nil and CandidateState ~= nil
                and not IsInCheck(CandidateState, CurrentState.Turn)
            local AvoidsThirdOccurrence = not AvoidRepeatedCandidates
                or not PvReachesThreefold(Fen, Candidate.Pv, RepetitionHistory)
            if LeavesKingSafe and AvoidsThirdOccurrence
            and Loss >= Profile.MinLoss and Loss <= Profile.MaxLoss then
                local From = SquareToIndex(Candidate.Move:sub(1, 2))
                local To = SquareToIndex(Candidate.Move:sub(3, 4))
                local TargetPiece = To and CurrentState.Board[To] or "."
                local IsCapture = TargetPiece ~= "."
                    or (From ~= nil and To ~= nil and IsEnPassantCapture(CurrentState, From, To))
                local IsPromotion = Candidate.Move:len() >= 5
                local GivesCheck = CandidateState ~= nil
                    and IsInCheck(CandidateState, CandidateState.Turn)
                local Style = PlayStyles[Configuration["Play Style"] or "Magnus"] or PlayStyles.Magnus
                local Bias = Style.Bias or "steady"
                local Preference = math.random() * 0.08

                if Bias == "attacking" then
                    Preference = Preference + (GivesCheck and 1.25 or 0)
                    Preference = Preference + (IsCapture and 0.45 or 0)
                    Preference = Preference + (IsPromotion and 0.8 or 0)
                    Preference = Preference - Loss * 0.08
                elseif Bias == "positional" then
                    Preference = Preference - Loss * 1.5
                    Preference = Preference + (GivesCheck and 0.05 or 0)
                elseif Bias == "counterplay" then
                    Preference = Preference + (GivesCheck and 0.8 or 0)
                    Preference = Preference + (IsCapture and 0.35 or 0)
                    Preference = Preference - Loss * 0.12
                elseif Bias == "chaotic" then
                    Preference = Preference + Loss * 0.7 + math.random() * 0.45
                elseif Bias == "weak" then
                    Preference = Preference + Loss * 0.35 + (GivesCheck and 0.05 or 0)
                else
                    Preference = Preference - Loss * 0.25
                end

                -- Against a consistently accurate opponent, favor the cleaner end
                -- of the selected inaccuracy band. Against an error-prone opponent,
                -- give forcing checks/captures a small practical-play preference.
                local OpponentStats = Configuration["Opponent Model Stats"] or {}
                local OpponentSamples = tonumber(OpponentStats.Samples) or 0
                local OpponentQuality = tonumber(OpponentStats.Quality) or 0.5
                if OpponentSamples >= 3 then
                    if OpponentQuality >= 0.82 then
                        Preference = Preference - Loss * 0.45
                    elseif OpponentQuality <= 0.42 then
                        Preference = Preference + (GivesCheck and 0.30 or 0)
                        Preference = Preference + (IsCapture and 0.15 or 0)
                    end
                end

                table.insert(Eligible, {
                    Move = Candidate.Move,
                    Loss = Loss,
                    Preference = Preference,
                })
            elseif LeavesKingSafe and AvoidsThirdOccurrence
            and (PlayStyles[Configuration["Play Style"] or "Magnus"] or PlayStyles.Magnus).Bias == "chaotic"
            and Loss > 0 and Loss <= InaccuracyProfiles.Beginner.MaxLoss then
                -- The 1 Elo preset may use the weakest safe cached alternative available
                -- when none lands exactly inside its preferred band. This is still an
                -- analyzed candidate, not a randomly fabricated or illegal move.
                table.insert(Eligible, {
                    Move = Candidate.Move,
                    Loss = Loss,
                    Preference = Loss + math.random() * 0.45,
                })
            end
        end
    end

    if #Eligible == 0 then
        return ChooseLocalInaccuracy(Fen, BaselineMove, Session, Result)
    end

    table.sort(Eligible, function(A, B)
        return A.Preference > B.Preference
    end)

    -- Choose from a small top pool so the same style still has natural variation.
    local PoolSize = math.min(3, #Eligible)
    local Selected = Eligible[math.random(1, PoolSize)]
    return Selected.Move, Selected.Loss
end

local function IsBadlyLosing(Result, Fen)
    local SideToMove = Fen:match("%s([wb])%s")
    if not SideToMove then
        return false
    end
    local Perspective = SideToMove == "w" and 1 or -1

    if Result.Mate ~= nil then
        return (Result.Mate * Perspective) < 0
    end
    if Result.Evaluation ~= nil then
        return (Result.Evaluation * Perspective) <= -DRAW_LOSS_THRESHOLD
    end
    return false
end

local function ChooseDrawRoute(Fen, Session, BaselineMove, Result, CloudData)
    if not Configuration["Draw Hunt"] or not IsBadlyLosing(Result, Fen) then
        return nil, nil, nil
    end
    if not CandidateLinesMatch(BaselineMove, CloudData) then
        return nil, nil, "No matching cached draw lines"
    end

    local Candidates = CloudData.Candidates
    local Baseline = FindBaselineCandidate(BaselineMove, CloudData)
    if not Baseline then
        return nil, nil, "Stockfish move absent from cached MultiPV"
    end
    local BestScore = Baseline.Score
    local HistoryCounts = BuildHistoryPositionCounts(Session, Fen)
    local StalemateChoices = {}
    local RepetitionChoices = {}
    local NearDrawChoices = {}

    for _, Candidate in ipairs(Candidates) do
        local Loss = BestScore - Candidate.Score
        if Loss >= -0.01 and Loss <= MAX_DRAW_ROUTE_LOSS then
            if PvReachesStalemate(Fen, Candidate.Pv) then
                table.insert(StalemateChoices, {
                    Move = Candidate.Move,
                    Loss = math.max(0, Loss),
                    Reason = "PV predicts opponent stalemate",
                })
            elseif PvReachesThreefold(Fen, Candidate.Pv, HistoryCounts) then
                table.insert(RepetitionChoices, {
                    Move = Candidate.Move,
                    Loss = math.max(0, Loss),
                    Reason = "threefold route",
                })
            elseif math.abs(Candidate.Score) <= DRAW_NEAR_ZERO then
                table.insert(NearDrawChoices, {
                    Move = Candidate.Move,
                    Loss = math.max(0, Loss),
                    Reason = "near-equal draw line",
                })
            end
        end
    end

    local Choices = #StalemateChoices > 0 and StalemateChoices
        or (#RepetitionChoices > 0 and RepetitionChoices or NearDrawChoices)
    if #Choices == 0 then
        return nil, nil, "No draw route found in cached lines"
    end

    table.sort(Choices, function(A, B)
        return A.Loss < B.Loss
    end)
    local Pick = Choices[1]
    return Pick.Move, Pick.Reason, Pick.Loss
end

local MAX_REPETITION_ROUTE_LOSS = 0.90
local MAX_ZUGZWANG_ROUTE_LOSS = 0.55

local function GetBotRelativeEvaluation(Result, Fen, Fallback)
    local SideToMove = Fen and Fen:match("%s([wb])%s")
    local Eval = Result and tonumber(Result.Evaluation)
    if Eval == nil then Eval = tonumber(Fallback) end
    if Eval == nil or not SideToMove then return nil end
    return Eval * (SideToMove == "w" and 1 or -1)
end

local function GetCurrentRepetitionCount(Session, Fen)
    local Counts = BuildHistoryPositionCounts(Session, Fen)
    local Key = PositionKey(Fen)
    local Count = Key and Counts[Key] or 1
    return math.max(1, tonumber(Count) or 1), Counts
end

return {
    CandidateLinesMatch = CandidateLinesMatch,
    ChooseLocalInaccuracy = ChooseLocalInaccuracy,
    ChooseHumanizedSlip = ChooseHumanizedSlip,
    SetShowmanshipStatus = SetShowmanshipStatus,
    ShowmanshipPly = ShowmanshipPly,
    GetShowmanshipState = GetShowmanshipState,
    IsOwnCriticalPieceUnderPressure = IsOwnCriticalPieceUnderPressure,
    ShowmanshipCandidateShape = ShowmanshipCandidateShape,
    ChooseShowmanshipMove = ChooseShowmanshipMove,
    RecordShowmanshipApplied = RecordShowmanshipApplied,
    ChooseInaccuracy = ChooseInaccuracy,
    IsBadlyLosing = IsBadlyLosing,
    ChooseDrawRoute = ChooseDrawRoute,
    GetBotRelativeEvaluation = GetBotRelativeEvaluation,
    GetCurrentRepetitionCount = GetCurrentRepetitionCount,
    MaxRepetitionRouteLoss = MAX_REPETITION_ROUTE_LOSS,
    MaxZugzwangRouteLoss = MAX_ZUGZWANG_ROUTE_LOSS,
}
end)()

-- Smart repetition has two jobs: seek a repeat when the current game is going
-- badly, and avoid a repeat when Move Assist is clearly better. PVs are forecasts,
-- so this chooses a promising route rather than claiming a forced draw.
-- Keep late RC6 helpers on the existing engine table. This avoids exhausting
-- Luau top-level local registers in the large single-file client script.
SecondaryEngine._RC6 = SecondaryEngine._RC6 or {}

SecondaryEngine._RC6.ChooseRepetitionMove = function(Fen, Session, BaselineMove, Result, CloudData)
    if not Configuration["Repetition Strategy"]
    or not Configuration.InaccuracyBrain.CandidateLinesMatch(BaselineMove, CloudData) then
        return nil, nil, nil
    end

    local Baseline = FindBaselineCandidate(BaselineMove, CloudData)
    if not Baseline then return nil, nil, nil end

    local CurrentCount, HistoryCounts = Configuration.InaccuracyBrain.GetCurrentRepetitionCount(Session, Fen)
    Configuration["Repetition Status"] = "current position: " .. tostring(CurrentCount) .. " occurrence(s)"

    local Eval = Configuration.InaccuracyBrain.GetBotRelativeEvaluation(Result, Fen, Baseline.Score)
    if Eval == nil then return nil, nil, nil end

    local IsLosing = Eval <= -0.75
    local IsClearlyAhead = Eval >= 1.00
    local RepeatChoices = {}
    local SafeChoices = {}

    for _, Candidate in ipairs(CloudData.Candidates) do
        local Loss = Baseline.Score - Candidate.Score
        if Loss >= -0.02 then
            local Repeats = PvReachesThreefold(Fen, Candidate.Pv, HistoryCounts)
            if Repeats and Loss <= Configuration.InaccuracyBrain.MaxRepetitionRouteLoss then
                table.insert(RepeatChoices, {Move = Candidate.Move, Loss = math.max(0, Loss)})
            elseif not Repeats and Loss <= 0.45 then
                table.insert(SafeChoices, {Move = Candidate.Move, Loss = math.max(0, Loss)})
            end
        end
    end

    if IsLosing and #RepeatChoices > 0 then
        table.sort(RepeatChoices, function(A, B) return A.Loss < B.Loss end)
        local Pick = RepeatChoices[1]
        return Pick.Move, "seeking a threefold-repetition drawing route", Pick.Loss
    end

    local BaselineRepeats = PvReachesThreefold(Fen, Baseline.Pv, HistoryCounts)
    if (IsClearlyAhead or (CurrentCount >= 2 and not IsLosing))
    and BaselineRepeats and #SafeChoices > 0 then
        table.sort(SafeChoices, function(A, B) return A.Loss < B.Loss end)
        local Pick = SafeChoices[1]
        return Pick.Move, "avoiding a repetition while holding a better position", Pick.Loss
    end

    local Stats = Configuration["Opponent Model Stats"] or {}
    local OpponentQuality = tonumber(Stats.Quality) or 0.5
    if CurrentCount >= 2 and Eval <= 0.25 and OpponentQuality >= 0.78
    and #RepeatChoices > 0 then
        table.sort(RepeatChoices, function(A, B) return A.Loss < B.Loss end)
        local Pick = RepeatChoices[1]
        return Pick.Move, "taking a safe repeat against a consistently accurate opponent", Pick.Loss
    end

    return nil, nil, nil
end

SecondaryEngine._RC6.IsZugzwangEndgame = function(State)
    if not State then return false end
    local Queens, Rooks, Minors, Pawns = 0, 0, 0, 0
    for Index = 0, 63 do
        local Piece = State.Board[Index]
        if Piece and Piece ~= "." then
            local Kind = Piece:lower()
            if Kind == "q" then Queens = Queens + 1
            elseif Kind == "r" then Rooks = Rooks + 1
            elseif Kind == "b" or Kind == "n" then Minors = Minors + 1
            elseif Kind == "p" then Pawns = Pawns + 1 end
        end
    end
    -- Keep this deliberately conservative: zugzwang heuristics are most useful
    -- in king-and-pawn / minor-piece endings, not middlegames with heavy pieces.
    return Queens == 0 and Rooks == 0 and Minors <= 2 and Pawns <= 10
        and (Pawns > 0 or Minors >= 2)
end

-- This identifies low-mobility zugzwang pressure, not a mathematical proof that
-- every legal move loses. It uses actual legal move counts, endgame material,
-- candidate evaluation loss, and the candidate PV's likely opponent reply.
SecondaryEngine._RC6.ChooseZugzwangMove = function(Fen, BaselineMove, Result, CloudData)
    if not Configuration["Zugzwang Hunt"]
    or not Configuration.InaccuracyBrain.CandidateLinesMatch(BaselineMove, CloudData) then
        return nil, nil, nil
    end

    local State = ParsePositionFen(Fen)
    if not SecondaryEngine._RC6.IsZugzwangEndgame(State) then
        Configuration["Zugzwang Status"] = "not a zugzwang-prone endgame"
        return nil, nil, nil
    end

    local CurrentMobility = CountLegalMoves(Fen, State)
    local CurrentInCheck = IsInCheck(State, State.Turn)
    local CurrentRisk = not CurrentInCheck and CurrentMobility <= 4
    local Baseline = FindBaselineCandidate(BaselineMove, CloudData)
    if not Baseline then return nil, nil, nil end

    local BestChoice = nil
    for _, Candidate in ipairs(CloudData.Candidates) do
        local Loss = Baseline.Score - Candidate.Score
        if Loss >= -0.02 and Loss <= Configuration.InaccuracyBrain.MaxZugzwangRouteLoss then
            local AfterMoveFen = ApplyUciToFen(Fen, Candidate.Move)
            local OppState = AfterMoveFen and ParsePositionFen(AfterMoveFen)
            if OppState and not IsInCheck(OppState, State.Turn) then
                local OppMobility = CountLegalMoves(AfterMoveFen, OppState)
                local OppInCheck = IsInCheck(OppState, OppState.Turn)
                local OurNextMobility = nil

                local FirstMove, SecondMove
                if type(Candidate.Pv) == "string" then
                    FirstMove, SecondMove = Candidate.Pv:match("^(%S+)%s+(%S+)")
                end
                SecondMove = GetUCI(SecondMove)
                if GetUCI(FirstMove) == Candidate.Move and SecondMove then
                    local AfterReplyFen = ApplyUciToFen(AfterMoveFen, SecondMove)
                    local OurNextState = AfterReplyFen and ParsePositionFen(AfterReplyFen)
                    if OurNextState and OurNextState.Turn == State.Turn then
                        OurNextMobility = CountLegalMoves(AfterReplyFen, OurNextState)
                    end
                end

                local CreatesPressure = OppMobility > 0 and OppMobility <= 3
                    and not OppInCheck and Candidate.Score >= -0.25
                local EscapesLowMobility = CurrentRisk and OurNextMobility ~= nil
                    and OurNextMobility > CurrentMobility
                local AvoidsSelfLock = CurrentRisk and OurNextMobility ~= nil
                    and OurNextMobility <= 1

                if CreatesPressure or EscapesLowMobility then
                    local Preference = -Loss * 2.0
                    if CreatesPressure then
                        Preference = Preference + (4 - OppMobility) * 0.9
                    end
                    if EscapesLowMobility then
                        Preference = Preference + math.min(6, OurNextMobility - CurrentMobility) * 0.55
                    end
                    if AvoidsSelfLock then Preference = Preference - 2.0 end

                    if not BestChoice or Preference > BestChoice.Preference then
                        BestChoice = {
                            Move = Candidate.Move,
                            Loss = math.max(0, Loss),
                            Preference = Preference,
                            Reason = CreatesPressure and "low-mobility zugzwang pressure"
                                or "avoiding a low-mobility endgame bind",
                        }
                    end
                end
            end
        end
    end

    if BestChoice then
        Configuration["Zugzwang Status"] = BestChoice.Reason
        return BestChoice.Move, BestChoice.Reason, BestChoice.Loss
    end

    Configuration["Zugzwang Status"] = CurrentRisk
        and "possible zugzwang risk; no safe escape candidate cached"
        or "no useful low-mobility setup in cached lines"
    return nil, nil, nil
end

--// Grandmaster tactical audit ------------------------------------------------
-- The Stockfish primary API (StockfishOnline) reports mate distance with a positive sign when White
-- is mating and a negative sign when Black is mating. Convert that to the mover's
-- perspective after replaying the candidate move.
SecondaryEngine._RC6.AuditSelectedMove = function(Fen, Move, ReferenceResult, IntentionalLoss, ForceAudit)
    local ShouldAudit = ForceAudit == true
        or (Configuration["Grandmaster Mode"] and Configuration["GM Tactical Audit"])
    if not ShouldAudit then
        return true, "GM audit disabled", nil
    end

    local NextFen = ApplyUciToFen(Fen, Move)
    if not NextFen then
        if ForceAudit then
            return false, "second-engine candidate could not be replayed for verification", nil
        end
        return true, "GM audit skipped: move replay unavailable", nil
    end

    local SideToMove = Fen:match("%s([wb])%s")
    local Perspective = SideToMove == "w" and 1 or (SideToMove == "b" and -1 or nil)
    if not Perspective then
        if ForceAudit then
            return false, "second-engine candidate rejected: invalid turn field", nil
        end
        return true, "GM audit skipped: invalid turn", nil
    end

    -- This is a second, independent engine search of the position after the
    -- candidate. A temporary provider failure should not deadlock Auto Play.
    local ReplyAnalysis, AuditError = Configuration.Best_Move(NextFen)
    if not ReplyAnalysis then
        -- If the Stockfish service is unavailable, use the independent local
        -- H engine to audit the reply rather than treating an outage as a mate.
        local LocalReply = RunSecondEngine(NextFen)
        if LocalReply then
            local ChildTurn = NextFen:match("%s([wb])%s")
            local WhiteEval = (tonumber(LocalReply.ScorePawns) or 0)
                * (ChildTurn == "w" and 1 or -1)
            ReplyAnalysis = {
                Move = LocalReply.Move,
                Evaluation = WhiteEval,
                Mate = nil,
                Continuation = table.concat(LocalReply.PV or {}, " "),
                Depth = LocalReply.Depth,
            }
        end
    end
    if not ReplyAnalysis then
        if ForceAudit then
            return false, "candidate audit unavailable from both engines: " .. tostring(AuditError), nil
        end
        return true, "GM audit unavailable; candidate retained: " .. tostring(AuditError), nil
    end

    if ReplyAnalysis.Mate ~= nil then
        local MateForMover = (tonumber(ReplyAnalysis.Mate) or 0) * Perspective
        if MateForMover < 0 then
            return false, "candidate permits forced mate against the mover", ReplyAnalysis
        end
    end

    local BeforeEval = ReferenceResult and tonumber(ReferenceResult.Evaluation)
    local AfterEval = tonumber(ReplyAnalysis.Evaluation)
    if BeforeEval ~= nil and AfterEval ~= nil then
        local BeforeForMover = BeforeEval * Perspective
        local AfterForMover = AfterEval * Perspective
        local EvalDrop = BeforeForMover - AfterForMover
        local AllowedDrop = tonumber(Configuration["GM Audit Threshold"])
            or 0.95

        if IntentionalLoss ~= nil then
            AllowedDrop = AllowedDrop + math.max(0, tonumber(IntentionalLoss) or 0)
                + (tonumber(Configuration["GM Inaccuracy Audit Margin"]) or 0.55)
        end

        if EvalDrop > AllowedDrop then
            return false, string.format(
                "candidate failed tactical audit (%.2f pawn drop; limit %.2f)",
                EvalDrop,
                AllowedDrop
            ), ReplyAnalysis
        end
    end

    return true, "GM tactical audit passed", ReplyAnalysis
end

--// Best-move request: book first, then Stockfish ----------------------------

SecondaryEngine._RC6.SetBestArrow = function(From, To, Source)
    local ArrowColor = Color3.fromRGB(120, 230, 130)
    if Source == "Inaccuracy" then
        ArrowColor = Color3.fromRGB(255, 190, 90)
    elseif Source == "Humanization" then
        ArrowColor = Color3.fromRGB(160, 220, 165)
    elseif Source == "Showmanship" then
        ArrowColor = Color3.fromRGB(255, 150, 105)
    elseif Source == "Predicted Reply" then
        ArrowColor = Color3.fromRGB(90, 190, 255)
    elseif Source == "Draw Hunt" then
        ArrowColor = Color3.fromRGB(100, 180, 255)
    elseif Source == "Levy Sacrifice" then
        ArrowColor = Color3.fromRGB(205, 125, 255)
    elseif Source == "Zugzwang" then
        ArrowColor = Color3.fromRGB(110, 220, 230)
    elseif Source == "Repetition" then
        ArrowColor = Color3.fromRGB(120, 210, 150)
    elseif Source == "Second Engine" then
        ArrowColor = Color3.fromRGB(100, 190, 235)
    elseif Source == "Grandmaster Council" then
        ArrowColor = Color3.fromRGB(210, 125, 245)
    elseif Source == "RoBot" then
        ArrowColor = Color3.fromRGB(90, 205, 245)
    end

    pcall(function()
        App.board:setArrow("best", From, To, ArrowColor, 0.2)
    end)
end

SecondaryEngine._RC6.GetPVMove = function(PvText, WantedIndex)
    if type(PvText) ~= "string" or PvText == "" then
        return nil
    end
    local Seen = 0
    for Token in string.gmatch(PvText, "%S+") do
        local Uci = GetUCI(Token)
        if Uci then
            Seen = Seen + 1
            if Seen == WantedIndex then
                return Uci
            end
        end
    end
    return nil
end

SecondaryEngine._RC6.PredictOpponentReply = function(Fen, SelectedMove, Result, CloudData, ReplyAnalysis)
    -- Best source: a fresh engine search of the position after the chosen move.
    if ReplyAnalysis and GetUCI(ReplyAnalysis.Move) then
        return ReplyAnalysis.Move, "Stockfish reply search"
    end

    -- Cached MultiPV lines provide a candidate-specific principal variation.
    if CloudData and type(CloudData.Candidates) == "table" then
        for _, Candidate in ipairs(CloudData.Candidates) do
            if Candidate.Move == SelectedMove then
                local Reply = SecondaryEngine._RC6.GetPVMove(Candidate.Pv, 2)
                if Reply then
                    return Reply, "cached MultiPV continuation"
                end
            end
        end
    end

    -- When Move Assist keeps the engine's root move, the second move in the root PV
    -- is the engine's predicted opponent reply.
    if Result and SelectedMove == Result.Move then
        local Reply = SecondaryEngine._RC6.GetPVMove(Result.Continuation, 2)
        if Reply then
            return Reply, "Stockfish principal variation"
        end
    end

    return nil, "no candidate-specific reply line"
end

SecondaryEngine._RC6.BuildThreePlyPreview = function(SelectedMove, Result, CloudData, ReplyAnalysis)
    local PvText = nil
    if CloudData and type(CloudData.Candidates) == "table" then
        for _, Candidate in ipairs(CloudData.Candidates) do
            if Candidate.Move == SelectedMove then
                PvText = Candidate.Pv
                break
            end
        end
    end
    if not PvText and Result and SelectedMove == Result.Move then
        PvText = Result.Continuation
    end

    local Moves = {}
    if type(PvText) == "string" then
        for Token in string.gmatch(PvText, "%S+") do
            local Uci = GetUCI(Token)
            if Uci then
                table.insert(Moves, Uci)
                if #Moves >= 3 then break end
            end
        end
    end
    if #Moves == 0 or Moves[1] ~= SelectedMove then
        Moves = {SelectedMove}
    end
    if #Moves < 3 and ReplyAnalysis and type(ReplyAnalysis.PV) == "table" then
        for _, Move in ipairs(ReplyAnalysis.PV) do
            local Uci = GetUCI(Move)
            if Uci and Uci ~= Moves[#Moves] then
                table.insert(Moves, Uci)
                if #Moves >= 3 then break end
            end
        end
    end
    while #Moves > 3 do table.remove(Moves) end
    return table.concat(Moves, " ")
end

SecondaryEngine._RC6.GetCandidatePvForMove = function(SelectedMove, Result, CloudData)
    if CloudData and type(CloudData.Candidates) == "table" then
        for _, Candidate in ipairs(CloudData.Candidates) do
            if GetUCI(Candidate.Move) == SelectedMove and type(Candidate.Pv) == "string" then
                return Candidate.Pv, "selected MultiPV line"
            end
        end
    end
    if Result and SelectedMove == GetUCI(Result.Move) and type(Result.Continuation) == "string" then
        return Result.Continuation, "primary Stockfish PV"
    end
    return nil, "no selected-move PV"
end

SecondaryEngine._RC6.BuildPredictiveReplyCache = function(Fen, SelectedMove, Result, CloudData, ReplyAnalysis, Session)
    if Configuration["Predictive Premoves"] ~= true then
        Configuration["Predictive Reply Cache"] = nil
        Configuration["Prediction Cache Status"] = "disabled"
        return nil
    end
    local IsBullet = Configuration["LuaEng+ Bullet Mode"] == true
        and (Configuration["Engine Mode"] == "LuaEng+" or (Result and Result.EngineKind == "LuaEng+"))
    if type(SecondaryEngine.GetLegalMoves) ~= "function"
        or type(SecondaryEngine.Analyze) ~= "function"
        or type(SecondaryEngine.IsLegalMove) ~= "function" then
        Configuration["Prediction Cache Status"] = "legal reply search unavailable"
        return nil
    end

    local AfterOurMove = ApplyUciToFen(Fen, SelectedMove)
    if not AfterOurMove then
        Configuration["Prediction Cache Status"] = "root move could not be replayed"
        return nil
    end
    local LegalCallOk, OpponentMoves, LegalError = pcall(SecondaryEngine.GetLegalMoves, AfterOurMove)
    if not LegalCallOk or type(OpponentMoves) ~= "table" then
        Configuration["Prediction Cache Status"] = "opponent legal moves unavailable · " .. tostring(LegalError)
        return nil
    end
    if IsBullet and #OpponentMoves > 0 then
        local PvRoot, PvReply = nil, nil
        if type(Result) == "table" and type(Result.Continuation) == "string" then
            PvRoot, PvReply = Result.Continuation:match("^(%S+)%s+(%S+)")
        end
        if GetUCI(PvRoot) == SelectedMove and GetUCI(PvReply)
            and SecondaryEngine.IsLegalMove(AfterOurMove, GetUCI(PvReply)) then
            OpponentMoves = {GetUCI(PvReply)}
        else
            OpponentMoves = {OpponentMoves[1]}
        end
    end

    local Generation = (tonumber(Configuration["Prediction Cache Generation"]) or 0) + 1
    Configuration["Prediction Cache Generation"] = Generation
    local Entries = {}
    local CacheObject = {
        Session=Session, RootFen=Fen, RootMove=SelectedMove,
        CreatedAt=os.clock(), Entries=Entries,
        LegalOpponentReplies=#OpponentMoves, Completed=0, Complete=false,
        RequestedReplyDepth=IsBullet and 7 or math.clamp(
            math.floor(tonumber(Configuration["LuaEng+ Reply Search Depth"]) or 20), 2, 20
        ),
    }
    -- Publish the live entry table before searching. Bullet play can consume a
    -- verified branch as soon as it is ready while the remaining legal replies
    -- continue to be analyzed in the background.
    Configuration["Predictive Reply Cache"] = CacheObject
    Configuration["Prediction Cache Status"] = IsBullet
        and "bullet ponder · caching the expected PV reply only"
        or string.format("ponder · 0/%d legal replies searched · RoBot NNUE active when valid", #OpponentMoves)
    if PredictionStatusLabel then PredictionStatusLabel.Text = Configuration["Prediction Cache Status"] end

    local BranchHistory = not IsBullet and BuildSecondaryHistoryFens(Session, Fen) or nil
    if type(BranchHistory) == "table" then
        BranchHistory = table.clone(BranchHistory)
        BranchHistory[#BranchHistory+1] = Fen
        BranchHistory[#BranchHistory+1] = AfterOurMove
    end

    -- Rank opponent replies for normal play. Bullet mode has already reduced this
    -- to the expected PV reply to avoid a background all-branch CPU spike.
    local Branches = {}
    for _, OpponentMove in ipairs(OpponentMoves) do
        local OpponentFen = ApplyUciToFen(AfterOurMove, OpponentMove)
        if OpponentFen then
            local EvalOk, OurScore = false, nil
            if not IsBullet then
                EvalOk, OurScore = pcall(SecondaryEngine.EvaluatePosition, OpponentFen)
            end
            local FactsOk, Facts = pcall(GetMoveFacts, AfterOurMove, OpponentMove)
            Facts = FactsOk and type(Facts) == "table" and Facts or {}
            local State = ParsePositionFen(OpponentFen)
            local GivesCheck = State and IsInCheck(State, State.Turn) or false
            local OpponentPressure = EvalOk and type(OurScore) == "number" and -OurScore or 0
            local OpponentStats = Configuration["Opponent Model Stats"] or {}
            local OpponentQuality = math.clamp(tonumber(OpponentStats.Quality) or 0.5, 0, 1)
            local Priority = OpponentPressure * (0.85 + OpponentQuality * 0.30)
                + (GivesCheck and 1.25 or 0)
                + (Facts.IsPromotion and 1.50 or 0)
                + (Facts.IsCapture and 0.18 or 0)
            Branches[#Branches+1] = {
                Move=OpponentMove, Fen=OpponentFen,
                Priority=Priority, GivesCheck=GivesCheck,
                IsCapture=Facts.IsCapture == true,
                IsPromotion=Facts.IsPromotion == true,
                StaticOpponentScore=OurScore, OpponentQuality=OpponentQuality,
            }
        end
    end
    table.sort(Branches, function(A, B)
        if A.Priority == B.Priority then return A.Move < B.Move end
        return A.Priority > B.Priority
    end)
    if IsBullet then
        while #Branches > 1 do table.remove(Branches) end
    end

    local SearchDepth = IsBullet and 6 or math.clamp(
        math.floor(tonumber(Configuration["LuaEng+ Reply Search Depth"]) or 20), 2, 20
    )
    local SearchMs = IsBullet
        and math.clamp(tonumber(Configuration["LuaEng+ Reply Search Ms"]) or 10, 8, 12)
        or math.clamp(tonumber(Configuration["LuaEng+ Reply Search Ms"]) or 250, 25, 600)
    local SearchNodes = IsBullet
        and (UserInputService.TouchEnabled and 1200 or 1600)
        or (UserInputService.TouchEnabled and 48000 or 64000)
    local PonderStartedAt = os.clock()

    task.spawn(function()
        local Completed, TerminalReplies, UnsafeReplies, UnverifiedReplies = 0, 0, 0, 0
        local TotalAchievedDepth, DeepestAchievedDepth = 0, 0
        for Index, Branch in ipairs(Branches) do
            if IsBullet and (os.clock() - PonderStartedAt) * 1000 >= 25 then break end
            if Closed or Generation ~= Configuration["Prediction Cache Generation"]
                or Configuration["Last Session"] ~= Session
                or Configuration["Predictive Premoves"] ~= true then
                return
            end

            local OurMoves = SecondaryEngine.GetLegalMoves(Branch.Fen)
            if type(OurMoves) == "table" and #OurMoves == 0 then
                TerminalReplies = TerminalReplies + 1
            elseif type(OurMoves) == "table" then
                local SearchOk, Analysis = pcall(function()
                    return SecondaryEngine.Analyze(Branch.Fen, {
                        Depth=SearchDepth,
                        NodeLimit=SearchNodes,
                        TimeLimitMs=SearchMs,
                        HistoryFens=BranchHistory,
                        UsePersistentTT=true,
                    })
                end)
                local BestMove = SearchOk and type(Analysis) == "table"
                    and GetUCI(Analysis.BestMove) or nil
                local AchievedDepth = SearchOk and type(Analysis) == "table"
                    and (tonumber(Analysis.Depth) or 0) or 0
                local BestChildFen = BestMove and ApplyUciToFen(Branch.Fen, BestMove) or nil
                local LegalOk, IsLegal = false, false
                if BestMove then
                    LegalOk, IsLegal = pcall(SecondaryEngine.IsLegalMove, Branch.Fen, BestMove)
                end

                if BestMove and BestChildFen and LegalOk and IsLegal and AchievedDepth >= (IsBullet and 2 or 1) then
                    local RootPerspective = Branch.Fen:match("%s([wb])%s") == "w" and 1 or -1
                    local OpponentForcedMate = tonumber(Analysis.Mate)
                        and (tonumber(Analysis.Mate) * RootPerspective) < 0
                    if not OpponentForcedMate then
                        local Key = GetMultiPVCacheKey(Branch.Fen)
                        if Key then
                            Entries[#Entries+1] = {
                                Key=Key, Fen=Branch.Fen, Move=BestMove,
                                OpponentMove=Branch.Move, Session=Session,
                                CreatedAt=os.clock(), Source="RoBot bounded reply search",
                                ForecastPly=1, StaticScore=Analysis.ScorePawns,
                                SearchDepth=AchievedDepth, SearchDepthTarget=SearchDepth,
                                SearchNodes=Analysis.Nodes,
                                PV=type(Analysis.PV) == "table" and table.concat(Analysis.PV, " ") or BestMove,
                                OpponentPriority=Branch.Priority, OpponentGivesCheck=Branch.GivesCheck,
                                IsCapture=Branch.IsCapture, IsPromotion=Branch.IsPromotion,
                            }
                            TotalAchievedDepth = TotalAchievedDepth + AchievedDepth
                            DeepestAchievedDepth = math.max(DeepestAchievedDepth, AchievedDepth)
                        else
                            UnverifiedReplies = UnverifiedReplies + 1
                        end
                    else
                        UnsafeReplies = UnsafeReplies + 1
                    end
                elseif SearchOk and type(Analysis) == "table" and Analysis.IsCheckmate == true then
                    -- The opponent's reply ended the game. No premove exists.
                    TerminalReplies = TerminalReplies + 1
                else
                    UnverifiedReplies = UnverifiedReplies + 1
                end
            else
                UnverifiedReplies = UnverifiedReplies + 1
            end

            Completed = Completed + 1
            CacheObject.Completed = Completed
            CacheObject.TerminalReplies = TerminalReplies
            CacheObject.UnsafeReplies = UnsafeReplies
            CacheObject.UnverifiedReplies = UnverifiedReplies
            CacheObject.Entries = Entries
            -- A currently-ready exact-position branch can be consumed immediately.
            if Index % 2 == 0 then
                local MeanDepth = #Entries > 0 and (TotalAchievedDepth / #Entries) or 0
                Configuration["Prediction Cache Status"] = string.format(
                    IsBullet and "bullet ponder · %d/%d PV reply · %d ready · avg d%.1f"
                        or "ponder · %d/%d legal replies · %d ready · avg d%.1f · %d unsafe · %d unverified",
                    Completed, #Branches, #Entries, MeanDepth, UnsafeReplies, UnverifiedReplies)
                if PredictionStatusLabel then PredictionStatusLabel.Text = Configuration["Prediction Cache Status"] end
            end
            task.wait()
        end

        if Closed or Configuration["Predictive Premoves"] ~= true
            or Generation ~= Configuration["Prediction Cache Generation"]
            or Configuration["Last Session"] ~= Session then return end
        CacheObject.Complete = true
        CacheObject.FinishedAt = os.clock()
        CacheObject.AverageAchievedDepth = #Entries > 0 and (TotalAchievedDepth / #Entries) or 0
        CacheObject.DeepestAchievedDepth = DeepestAchievedDepth
        Configuration["Predictive Reply Cache"] = CacheObject
        local Top = Branches[1]
        if Top then
            Configuration["Opponent Forecast UCI"] = Top.Move
            Configuration["Opponent Forecast"] = Top.Move .. (Top.GivesCheck and " · forcing check" or " · strongest pressure line first")
            Configuration["Opponent Forecast Confidence"] = SecondaryEngine._RC6.GetOpponentForecastConfidence()
        end
        Configuration["Prediction Cache Status"] = string.format(
            IsBullet and "bullet ponder complete · avg d%.1f · %d/%d PV reply · %d premove ready"
                or "ponder complete · avg d%.1f · %d/%d replies · %d premoves ready · %d terminal · %d unsafe · %d unverified",
            CacheObject.AverageAchievedDepth, Completed, #Branches, #Entries, TerminalReplies, UnsafeReplies, UnverifiedReplies)
        if PredictionStatusLabel then PredictionStatusLabel.Text = Configuration["Prediction Cache Status"] end
    end)
    return nil
end

SecondaryEngine._RC6.TryConsumePredictedReply = function(Session, Fen)
    if Configuration["Predictive Premoves"] ~= true then return nil end
    local Cache = Configuration["Predictive Reply Cache"]
    if type(Cache) ~= "table" or type(Cache.Entries) ~= "table" or #Cache.Entries == 0 then return nil end
    if Cache.Session ~= Session or os.clock() - (tonumber(Cache.CreatedAt) or 0) > 120 then
        Configuration["Predictive Reply Cache"] = nil
        Configuration["Prediction Cache Misses"] = (tonumber(Configuration["Prediction Cache Misses"]) or 0) + 1
        Configuration["Prediction Cache Status"] = "expired/session changed · recalculating"
        if PredictionStatusLabel then PredictionStatusLabel.Text = Configuration["Prediction Cache Status"] end
        return nil
    end

    local CurrentKey = GetMultiPVCacheKey(Fen)
    local MatchIndex, Match = nil, nil
    for Index, Entry in ipairs(Cache.Entries) do
        if Entry.Key == CurrentKey then MatchIndex, Match = Index, Entry break end
    end
    if not Match then
        if Cache.Complete ~= true then
            Configuration["Prediction Cache Misses"] = (tonumber(Configuration["Prediction Cache Misses"]) or 0) + 1
            Configuration["Prediction Cache Status"] = "reply branch not ready yet · live search fallback · ponder continues"
        else
            Configuration["Predictive Reply Cache"] = nil
            Configuration["Prediction Cache Misses"] = (tonumber(Configuration["Prediction Cache Misses"]) or 0) + 1
            Configuration["Prediction Cache Status"] = "opponent deviated from every forecast branch · live search fallback"
        end
        if PredictionStatusLabel then PredictionStatusLabel.Text = Configuration["Prediction Cache Status"] end
        return nil
    end

    local Move = GetUCI(Match.Move)
    if not Move or not SecondaryEngine.IsLegalMove(Fen, Move) or not IsPositionCurrent(Session, Fen) then
        Configuration["Predictive Reply Cache"] = nil
        Configuration["Prediction Cache Status"] = "cached reply failed live legality/state validation · discarded"
        if PredictionStatusLabel then PredictionStatusLabel.Text = Configuration["Prediction Cache Status"] end
        return nil
    end
    local From = Engine.algToIndex64(Move:sub(1,2))
    local To = Engine.algToIndex64(Move:sub(3,4))
    if From == nil or To == nil or From == To then return nil end

    -- Remove only the branch that was consumed. Earlier/later legal opponent
    -- replies remain available; the old loop discarded unrelated premove branches.
    table.remove(Cache.Entries, MatchIndex)
    if #Cache.Entries == 0 and Cache.Complete == true then
        Configuration["Predictive Reply Cache"] = nil
    end
    Configuration["Prediction Cache Hits"] = (tonumber(Configuration["Prediction Cache Hits"]) or 0) + 1
    Configuration["Prediction Cache Status"] = string.format(
        "PREMOVE HIT · forecast opponent reply %s · cached response %s · 1ms queue delay requested · poll/network latency may dominate",
        tostring(Match.OpponentMove), Move)
    if PredictionStatusLabel then PredictionStatusLabel.Text = Configuration["Prediction Cache Status"] end

    return {
        From=From, To=To, Fen=Fen, Uci=Move, Promotion=Move:sub(5,5),
        Source="Predicted Reply", Delay=math.clamp(tonumber(Configuration["Premove Delay"]) or 0.001, 0.001, 15),
        PredictedOpponentMove=Match.OpponentMove, PredictionPly=Match.ForecastPly,
    }
end

SecondaryEngine._RC6.GetOpponentForecastConfidence = function()
    local Stats = Configuration["Opponent Model Stats"] or {}
    local Samples = tonumber(Stats.Samples) or 0
    if Samples < 3 then
        return "low; still learning"
    end
    local Quality = tonumber(Stats.Quality) or 0.5
    if Quality >= 0.82 then
        return "high; consistent play"
    elseif Quality >= 0.58 then
        return "medium; mixed play"
    end
    return "low; frequent deviations"
end

SecondaryEngine._RC6.RequestBestMove = function(Session, Fen)
    Configuration["Request Token"] = Configuration["Request Token"] + 1
    local Token = Configuration["Request Token"]
    local ForceEngine = Configuration["Force Engine"]
    Configuration["Force Engine"] = false
    local EngineMode = Configuration["Engine Mode"] or "Auto"
    if EngineMode ~= "Stockfish" and EngineMode ~= "Local"
    and EngineMode ~= "LuaEng+" and EngineMode ~= "Auto" then
        EngineMode = "Auto"
        Configuration["Engine Mode"] = "Auto"
    end

    Configuration["Last FEN"] = Fen
    Configuration.Thinking = true
    local CachedPremove = SecondaryEngine._RC6.TryConsumePredictedReply(Session, Fen)
    if CachedPremove then
        Configuration.Thinking = false
        Configuration["Pending Move"] = CachedPremove
        Configuration["Opponent Forecast UCI"] = CachedPremove.PredictedOpponentMove
        Configuration["Opponent Forecast"] = tostring(CachedPremove.PredictedOpponentMove)
            .. " predicted · cached response " .. tostring(CachedPremove.Uci)
        Configuration["Auto Play Status"] = Configuration["Auto Play"]
            and "enabled · 1ms queue delay requested (poll/network may dominate)" or "predicted reply ready · autoplay off"
        EngineLabel.Text = "PREDICTIVE PREMOVE HIT\nOpponent played the expected move: "
            .. tostring(CachedPremove.PredictedOpponentMove)
            .. "\nCached legal reply: " .. tostring(CachedPremove.Uci)
            .. "\nRequested queue delay: 1ms · 10ms board polling / network latency may dominate"
        SecondaryEngine._RC6.SetBestArrow(CachedPremove.From, CachedPremove.To, "Predicted Reply")
        if PredictionStatusLabel then PredictionStatusLabel.Text = Configuration["Prediction Cache Status"] end
        return
    end
    if Configuration["Auto Play"] then
        Configuration["Auto Play Status"] = "enabled · thinking"
        UpdateToggle()
    end

    local StockfishNeedsRecovery = string.find(
        tostring(Configuration["Stockfish JSON Status"] or ""),
        "invalid/unavailable", 1, true
    ) ~= nil
    -- Once Stockfish has failed, do not let opening-book hits hide its recovery
    -- probe. The next position tests JSON again while RoBot is ready to take over.
    -- The opening book is part of Auto mode only. Explicit Stockfish / Local /
    -- Other selections must actually call the selected engine.
    if EngineMode == "Auto" and Configuration["Use Book"] and not ForceEngine
    and not StockfishNeedsRecovery then
        local BookMove, OpeningName = FindBookMove(Session.ucis, Fen)
        if BookMove then
            local SelectedGambit = Configuration["Selected Gambit"]
            local IsSelectedGambitLine =
                (SelectedGambit == "Evans" and string.find(OpeningName or "", "Evans", 1, true) ~= nil)
                or (SelectedGambit == "Alien" and string.find(OpeningName or "", "Alien Gambit", 1, true) ~= nil)
                or (SelectedGambit == "Crimson Azure" and string.find(OpeningName or "", "Crimson Azure", 1, true) ~= nil)
            local IsGambitBookLine = string.find(OpeningName or "", "Gambit", 1, true) ~= nil

            -- Preserve explicitly selected gambits and let the mixed gambit book
            -- play its prepared lines. Ordinary quiet book moves still pass through
            -- engine analysis when inaccuracy mode is enabled.
            local ActiveTarget = Configuration["Active Performance Target"]
                or Configuration["Performance Target"]
            local IsEliteTarget = ActiveTarget == "96-98" or ActiveTarget == "98-100"
            local ShouldPlayBook = not Configuration["Inaccuracy Mode"]
                or IsSelectedGambitLine or IsEliteTarget or IsGambitBookLine
            if ShouldPlayBook then
                local From = Engine.algToIndex64(BookMove:sub(1, 2))
                local To = Engine.algToIndex64(BookMove:sub(3, 4))

                if From ~= nil and To ~= nil and From ~= To
                and IsPositionCurrent(Session, Fen) then
                    Configuration.Thinking = false
                    Configuration["Pending Move"] = {
                        From = From,
                        To = To,
                        Fen = Fen,
                        Uci = BookMove,
                        Promotion = BookMove:sub(5, 5),
                        Source = "Book",
                    }

                    EngineLabel.Text = "Opening: " .. OpeningName .. "\nBook move: " .. BookMove
                        .. "\nOpening book takes priority over automatic engine selection"
                    UpdateStockfishEvalPanel(nil, nil, "opening book move · engine forecast next turn")
                    SecondaryEngine._RC6.SetBestArrow(From, To, "Book")
                    return
                end
            end
        end
    end

    local DriverHint = EngineMode == "Auto" and "Automatic engine selector"
        or ("Explicit engine mode: " .. EngineMode)
    EngineLabel.Text = DriverHint .. (EngineMode == "Auto"
        and "\nAuto order: Stockfish → Local on provider/JSON failure → LuaEng+ if Local is unavailable."
        or "\nOnly the selected engine will be used; no hidden engine fallback.")

    task.spawn(function()
        local WorkerOk, WorkerError = pcall(function()
        local AutoDriver = EngineMode
        local PositionProfile = GetEngineSelectionProfile(Fen)
        local LocalAnalysis = nil
        local Result, ErrorMessage = nil, nil
        local StockfishResult = nil
        local function TryStockfish()
            if type(Configuration.Best_Move) ~= "function" then
                return nil, "Stockfish adapter is unavailable"
            end
            local CallOk, R, E = pcall(Configuration.Best_Move, Fen, Token)
            if not CallOk then return nil, "Stockfish adapter exception: " .. tostring(R) end
            if R and R.Move and type(SecondaryEngine.IsLegalMove) == "function"
                and SecondaryEngine.IsLegalMove(Fen,R.Move) then
                R.EngineKind="Stockfish"
                StockfishResult=R
                return R
            end
            return nil,E or "Stockfish returned an invalid/illegal move"
        end
        local function TryLocal(IsFallback)
            local CallOk, A, E = pcall(RunSecondEngine,Fen,nil,nil,nil,true,Session)
            if not CallOk then return nil, "Local engine exception: " .. tostring(A) end
            if not A then return nil,E end
            local BuildOk, R = pcall(BuildLocalEngineResult,Fen,A,IsFallback==true,IsFallback and "Auto fallback" or nil)
            if not BuildOk then return nil, "Local result builder exception: " .. tostring(R) end
            if not R or type(SecondaryEngine.IsLegalMove) ~= "function"
                or not SecondaryEngine.IsLegalMove(Fen,R.Move) then
                return nil,"local engine move failed validation"
            end
            LocalAnalysis=A
            return R
        end
        local function TryLuaEngPlus()
            if type(Configuration.BuildLuaEngPlusResult) ~= "function" then
                return nil, "LuaEng+ adapter is unavailable"
            end
            local CallOk, R, E = pcall(Configuration.BuildLuaEngPlusResult,Fen,nil,nil,Session)
            if not CallOk then return nil, "LuaEng+ engine exception: " .. tostring(R) end
            return R, E
        end

        -- Tablebase is an Auto-mode service only. Explicit engine choices stay strict.
        local TablebaseResult, TablebaseError = nil, nil
        if EngineMode=="Auto" and Configuration["Use Syzygy Tablebase"]
        and type(Configuration.ProbeSyzygyTablebase) == "function" then
            local TablebaseOk, ProbeResult, ProbeError = pcall(Configuration.ProbeSyzygyTablebase,Fen,Token)
            if TablebaseOk then
                TablebaseResult,TablebaseError=ProbeResult,ProbeError
            else
                TablebaseError="Syzygy probe exception: " .. tostring(ProbeResult)
            end
        end
        if TablebaseResult then
            Result=TablebaseResult
            Result.EngineKind="Tablebase"
            Configuration["Engine Selector Status"]="Syzygy tablebase · exact endgame result"
        elseif EngineMode=="Stockfish" then
            Result,ErrorMessage=TryStockfish()
            Configuration["Engine Selector Status"]=Result and "explicit Stockfish mode" or ("Stockfish failed · "..tostring(ErrorMessage))
        elseif EngineMode=="Local" then
            Result,ErrorMessage=TryLocal(false)
            Configuration["Engine Selector Status"]=Result and "explicit Local fallback mode" or ("Local engine failed · "..tostring(ErrorMessage))
        elseif EngineMode=="LuaEng+" then
            Result,ErrorMessage=TryLuaEngPlus()
            Configuration["Engine Selector Status"]=Result and ("explicit LuaEng+ mode · "..tostring(Result.NativeEngine or "native")) or ("LuaEng+ engine failed · "..tostring(ErrorMessage))
        else
            -- Requested operating policy: Stockfish is always primary for blitz/rapid.
            -- Local is used only when every Stockfish provider fails validation/JSON;
            -- LuaEng+ is the final native bullet-oriented fallback.
            Result,ErrorMessage=TryStockfish()
            if Result then
                Configuration["Engine Selector Status"]="Auto selected Stockfish · primary blitz/rapid engine"
            else
                local StockError=ErrorMessage
                local Local,LocalErr=TryLocal(true)
                if Local then
                    Result=Local
                    Result.LocalFallback=true
                    Result.LocalFallbackReason=StockError
                    Configuration["Engine Selector Status"]="Auto fallback · Local active until Stockfish JSON recovers"
                else
                    ErrorMessage=tostring(StockError).." · Local: "..tostring(LocalErr)
                    Result,ErrorMessage=TryLuaEngPlus()
                    if Result then
                        Configuration["Engine Selector Status"]="Auto fallback · LuaEng+ native bullet engine"
                    else
                        Configuration["Engine Selector Status"]="Auto exhausted Stockfish → Local → LuaEng+"
                    end
                end
            end
        end
        if Result and (not Result.Move or not SecondaryEngine.IsLegalMove(Fen,Result.Move)) then
            Result=nil
            ErrorMessage="selected engine returned a move that failed local legality validation"
        end

        if Token ~= Configuration["Request Token"] or Closed or not Gui.Parent then
            return
        end

        if not IsPositionCurrent(Session, Fen) then
            Configuration.Thinking = false
            Configuration["Last FEN"] = nil
            return
        end

        if not Result then
            Configuration.Thinking = false
            Configuration.Clear_Arrow()
            Configuration["Last FEN"] = nil
            Configuration["Next Request"] = os.clock() + 1
            EngineLabel.Text = "Selected engine unavailable (" .. (EngineMode == "LuaEng+" and "LuaEng+" or tostring(EngineMode)) .. ").\n"
                .. string.sub(tostring(ErrorMessage), 1, 100)
            UpdateStockfishEvalPanel(nil, nil, "analysis unavailable")
            return
        end

        if Result.Tablebase then
            local From=Engine.algToIndex64(Result.Move:sub(1,2))
            local To=Engine.algToIndex64(Result.Move:sub(3,4))
            if From==nil or To==nil or not SecondaryEngine.IsLegalMove(Fen,Result.Move)
                or not IsPositionCurrent(Session,Fen) then
                Configuration.Thinking=false
                Configuration["Last FEN"]=nil
                EngineLabel.Text="SYZYGY RESULT REJECTED\nPosition or move validation failed."
                return
            end
            Configuration.Thinking=false
            Configuration["Pending Move"]={From=From,To=To,Fen=Fen,Uci=Result.Move,
                Promotion=Result.Move:sub(5,5),Source="Syzygy"}
            EngineLabel.Text="Engine: Syzygy Tablebase | "..tostring(Result.TablebaseCategory)
                .."\n"..tostring(Result.Continuation)
                .."\nExact WDL/DTZ probe · locally legal move verified"
            UpdateStockfishEvalPanel(nil,nil,Result.Continuation)
            SecondaryEngine._RC6.SetBestArrow(From,To,"Syzygy")
            return
        end

        RecordOpponentMoveQuality(Result, Fen)
        local SpecialistData=nil
        if not (Configuration["LuaEng+ Bullet Mode"] == true
            and Configuration["Engine Mode"] == "LuaEng+") then
            SpecialistData=RunFiveSpecialists(Fen)
        else
            Configuration["Five Specialist Status"]="deferred during LuaEng+ bullet move"
        end
        if SpecialistData then
            Configuration["Specialist Status"] = "Material / King / Pawn / Mobility / Tactics evaluated"
        end
        if Configuration["Repetition Strategy"] then
            local RepeatCount = Configuration.InaccuracyBrain.GetCurrentRepetitionCount(Session, Fen)
            Configuration["Repetition Status"] = "current position: "
                .. tostring(RepeatCount) .. " occurrence(s)"
        end
        UpdateOpponentProfile(Session, Fen)

        local UciMove = Result.Move
        local MoveSource = Result.EngineKind == "LuaEng+" and "LuaEng+"
            or ((Result.LocalFallback or Result.LocalSelected or Result.EngineKind == "Local") and "RoBot" or "Stockfish")
        local MoveNote = Result.LocalFallback
            and ("RoBot fallback · Stockfish JSON unavailable: " .. tostring(Result.LocalFallbackReason or "invalid response"))
            or (Result.LocalSelected and "RoBot selected · explicit Local mode" or nil)
        if Result.EngineKind == "LuaEng+" then MoveNote = "LuaEng+ native engine: " .. tostring(Result.NativeEngine or "LuaEng+") end
        local SelectedLoss = nil

        local InaccuracyRate = math.clamp(tonumber(Configuration["Inaccuracy Rate"]) or 0, 0, 100)
        local TryInaccuracy = Configuration["Showmanship Mode"] ~= true
            and Configuration["Inaccuracy Mode"] == true
            and Result.Mate == nil
            and InaccuracyRate > 0
            and math.random(1, 100) <= InaccuracyRate
        local TryDrawHunt = Configuration["Draw Hunt"] and Configuration.InaccuracyBrain.IsBadlyLosing(Result, Fen)
        local TryStyleSacrifice = Configuration["Play Style"] == "Levy"
            and Configuration["Levy Sacrifices"] == true
        local CurrentFeatureState = ParsePositionFen(Fen)
        local TryZugzwang = Configuration["Zugzwang Hunt"]
            and SecondaryEngine._RC6.IsZugzwangEndgame(CurrentFeatureState)
        local TryRepetition = Configuration["Repetition Strategy"] == true
        local CloudData = nil
        local CloudError = nil

        if Configuration["Use MultiPV"] and (MoveSource == "Stockfish" or (EngineMode == "Auto" and Result.EngineKind == "Stockfish")) then
            EngineLabel.Text = TryDrawHunt
                and "Losing badly. Checking draw routes..."
                or "Checking cached alternate lines..."
            CloudData, CloudError = RequestCloudCandidates(Fen, Result)

            if Token ~= Configuration["Request Token"] or Closed or not Gui.Parent then
                return
            end
            if not IsPositionCurrent(Session, Fen) then
                Configuration.Thinking = false
                Configuration["Last FEN"] = nil
                return
            end

            if CloudData and TryDrawHunt then
                local DrawMove, DrawReason, DrawLoss = Configuration.InaccuracyBrain.ChooseDrawRoute(
                    Fen, Session, UciMove, Result, CloudData
                )
                if DrawMove then
                    UciMove = DrawMove
                    MoveSource = "Draw Hunt"
                    MoveNote = DrawReason
                    SelectedLoss = DrawLoss
                end
            end

            if (MoveSource == "Stockfish" or MoveSource == "RoBot") and CloudData and TryRepetition then
                local RepeatMove, RepeatReason, RepeatLoss = SecondaryEngine._RC6.ChooseRepetitionMove(
                    Fen, Session, UciMove, Result, CloudData
                )
                if RepeatMove then
                    UciMove = RepeatMove
                    MoveSource = "Repetition"
                    MoveNote = RepeatReason
                    SelectedLoss = RepeatLoss
                end
            end

            if (MoveSource == "Stockfish" or MoveSource == "RoBot") and CloudData and TryZugzwang then
                local ZugMove, ZugReason, ZugLoss = SecondaryEngine._RC6.ChooseZugzwangMove(
                    Fen, UciMove, Result, CloudData
                )
                if ZugMove then
                    UciMove = ZugMove
                    MoveSource = "Zugzwang"
                    MoveNote = ZugReason
                    SelectedLoss = ZugLoss
                end
            end

            if (MoveSource == "Stockfish" or MoveSource == "RoBot") and TryStyleSacrifice then
                local SacrificeMove, SacrificeLoss, SacrificeReason = ChooseLevySacrifice(
                    Fen, UciMove, CloudData
                )
                if SacrificeMove then
                    UciMove = SacrificeMove
                    MoveSource = "Levy Sacrifice"
                    SelectedLoss = SacrificeLoss
                    MoveNote = SacrificeReason
                elseif SacrificeReason then
                    MoveNote = SacrificeReason
                end
            end

            if not CloudData and (TryDrawHunt or TryStyleSacrifice
                or TryZugzwang or TryRepetition) then
                MoveNote = "No cached MultiPV for draw/repetition/sacrifice alternatives"
            elseif CloudData and MoveSource == "Stockfish" and CloudError then
                MoveNote = CloudError
            end
        end

        -- Local-only mode builds its own scored candidate set; it never borrows
        -- Stockfish/CloudEval choices. LuaEng+/native mode keeps its own single move.
        if Configuration["SSB Enabled"] and not CloudData and MoveSource=="RoBot"
        and (EngineMode=="Local" or (EngineMode=="Auto" and Result.EngineKind=="Local")) then
            local LocalCandidates,LocalCandidateError=Configuration.StrategicBrain.BuildLocalStrategicCandidates(Fen,Result)
            if LocalCandidates then CloudData=LocalCandidates
            else Configuration["SSB Last Status"]="Local SSB unavailable · "..tostring(LocalCandidateError) end
        end

        -- SSB is a bounded strategic ranker. It only proposes another already-scored
        -- legal move; strict deeper verification is mandatory before the move is used.
        if Configuration["SSB Enabled"] and CloudData
        and (MoveSource=="Stockfish" or MoveSource=="RoBot")
        and (EngineMode~="LuaEng+") then
            local StrategicMove,StrategicData,StrategicNote=Configuration.StrategicBrain.Apply(Fen,UciMove,CloudData,Result)
            if StrategicMove and StrategicMove~=UciMove then
                local VerifyMode=(MoveSource=="Stockfish") and "Stockfish" or "Local"
                EngineLabel.Text="SSB candidate · verifying deeper continuation..."
                local Verified,VerifyNote=Configuration.StrategicBrain.Verify(Fen,StrategicMove,Result,VerifyMode,
                    math.min(0.30,(tonumber(Configuration["SSB Max Loss"]) or 0.18)+0.08))
                if Verified then
                    local OldMove=UciMove
                    UciMove=StrategicMove
                    MoveSource="SSB"
                    SelectedLoss=StrategicData and StrategicData.Loss or nil
                    MoveNote=tostring(StrategicNote).." · "..tostring(VerifyNote)
                    Configuration["SSB Last Status"]="APPLIED · "..tostring(VerifyNote)
                else
                    Configuration["SSB Last Status"]="REJECTED · "..tostring(VerifyNote)
                    MoveNote="SSB rejected; engine move retained · "..tostring(VerifyNote)
                end
            end
        elseif Configuration["SSB Enabled"] and MoveSource=="LuaEng+" then
            Configuration["SSB Last Status"]="native-only mode · no scored MultiPV from native module"
        end

        -- Inaccuracy selection is independent of MultiPV availability. Prefer cached
        -- lines when present; otherwise use RoBot's legal-move and reply-search fallback.
        if (MoveSource == "Stockfish" or MoveSource == "RoBot") and TryInaccuracy then
            local AlternateMove, Loss, InaccuracyReason = Configuration.InaccuracyBrain.ChooseInaccuracy(
                Fen, UciMove, CloudData, Session, Result
            )
            if AlternateMove then
                UciMove = AlternateMove
                MoveSource = "Inaccuracy"
                SelectedLoss = Loss
                MoveNote = InaccuracyReason or "analyzed inaccuracy alternative selected"
            else
                MoveNote = "Inaccuracy attempt: " .. tostring(InaccuracyReason or "no eligible alternative")
            end
        end

        -- Contextual showmanship takes one measured decision per turn. It first
        -- checks match phase, evaluation, king/queen/rook safety and cooldown, then
        -- ranks legal candidates by measured reply loss and plausible positional intent.
        local ShowmanshipClass = nil
        if Configuration["Showmanship Mode"] == true
        and Result.Mate == nil
        and (MoveSource == "Stockfish" or MoveSource == "RoBot" or MoveSource == "SSB") then
            local ShowMove, ShowLoss, ShowReason, ShowClass = Configuration.InaccuracyBrain.ChooseShowmanshipMove(
                Fen, UciMove, CloudData, Session, Result
            )
            if ShowMove then
                UciMove = ShowMove
                MoveSource = "Showmanship"
                SelectedLoss = ShowLoss
                MoveNote = ShowReason
                ShowmanshipClass = ShowClass
            end
        elseif Configuration["Showmanship Mode"] ~= true
        and (MoveSource == "Stockfish" or MoveSource == "RoBot" or MoveSource == "SSB") then
            -- Legacy subtle humanization remains available only when the new
            -- contextual system is deliberately switched off.
            local HumanizationRate = math.clamp(tonumber(Configuration["Humanization Percentage"]) or 0, 0, 100)
            if Result.Mate == nil and HumanizationRate > 0 and math.random(1,100) <= HumanizationRate then
                local HumanMove, HumanLoss, HumanReason = Configuration.InaccuracyBrain.ChooseHumanizedSlip(Fen, UciMove)
                if HumanMove then
                    UciMove = HumanMove
                    MoveSource = "Humanization"
                    SelectedLoss = HumanLoss
                    MoveNote = HumanReason
                end
            end
        end

        -- Let the independent local alpha-beta engine challenge the primary Stockfish move.
        -- Existing opening, draw, repetition, zugzwang, Levy and inaccuracy choices take priority.
        if MoveSource == "Stockfish" and AutoDriver ~= "RoBot"
        and Configuration["Use Second Engine"] then
            local SecondaryChoice = GetSecondEngineDecision(Fen, Result, Session)
            if SecondaryChoice then
                UciMove = SecondaryChoice.Move
                if not SecondaryChoice.SameMove then
                    MoveSource = "Second Engine"
                    MoveNote = SecondaryChoice.Note
                end
                Result.Move = SecondaryChoice.Move
                Result.Mate = SecondaryChoice.Mate
                Result.HasForcedMate = SecondaryChoice.HasForcedMate == true
                Result.ScorePawns = SecondaryChoice.ScorePawns
            end
        end

        -- The council only ranks near-best cached MultiPV lines. It never invents
        -- a legal move or bypasses the post-choice tactical audit.
        if (MoveSource == "Stockfish" or MoveSource == "Second Engine")
        and AutoDriver ~= "RoBot"
        and Configuration["Play Style"] == "Grandmaster Council" and CloudData then
            local CouncilMove, CouncilReason, CouncilLoss = ChooseGrandmasterCouncilMove(
                Fen, Result.Move, CloudData
            )
            if CouncilMove then
                UciMove = CouncilMove
                MoveSource = "Grandmaster Council"
                MoveNote = CouncilReason
                SelectedLoss = CouncilLoss
            elseif CouncilReason then
                MoveNote = CouncilReason
            end
        end

        -- Verify selected non-engine alternatives against a fresh Stockfish tactical search
        -- after the move. This preserves the requested inaccuracy bands but filters
        -- candidates that turn into forced mates or unexpectedly large tactical drops.
        local OpponentReplyAnalysis = nil
        local SpecialistWarning=HasSpecialistTacticalWarning(SpecialistData,Fen)
        if (Configuration["Grandmaster Mode"] or MoveSource == "Second Engine" or MoveSource == "Showmanship")
        and (MoveSource == "Inaccuracy" or MoveSource == "Humanization" or MoveSource == "Showmanship" or MoveSource == "Draw Hunt"
            or MoveSource == "Levy Sacrifice" or MoveSource == "Zugzwang"
            or MoveSource == "Repetition" or MoveSource == "Second Engine"
            or MoveSource == "Grandmaster Council" or MoveSource == "RoBot"
            or (MoveSource == "Stockfish" and SpecialistWarning)) then
            EngineLabel.Text = "GM tactical audit...\nChecking opponent's strongest reply."
            local AuditOk, AuditNote, AuditResult = SecondaryEngine._RC6.AuditSelectedMove(
                Fen,
                UciMove,
                Result,
                (MoveSource == "Inaccuracy" or MoveSource == "Humanization" or MoveSource == "Showmanship" or MoveSource == "Zugzwang"
                    or MoveSource == "Repetition" or MoveSource == "Draw Hunt")
                    and SelectedLoss or nil,
                MoveSource == "Second Engine" or MoveSource == "Grandmaster Council"
                    or MoveSource == "RoBot" or MoveSource == "Showmanship"
            )

            if not AuditOk then
                local WasSecondEngine = MoveSource == "Second Engine"
                local WasRiskyPrimary = MoveSource == "Stockfish" and SpecialistWarning
                if WasRiskyPrimary then
                    Configuration.Thinking = false
                    Configuration["Pending Move"] = nil
                    Configuration["Last FEN"] = nil
                    Configuration["Next Request"] = os.clock() + 1
                    Configuration["Board Sync Status"] = "primary candidate failed tactical warning audit"
                    EngineLabel.Text = "TACTICAL WARNING\nPrimary candidate failed the extra reply audit.\nAuto Play paused for a fresh analysis."
                    Configuration.DisableAutoPlay("Primary Stockfish move failed the tactical audit. Auto Play paused for safety.")
                    return
                end
                if Result.LocalFallback or Result.LocalSelected or Result.EngineKind=="Local" or Result.EngineKind=="LuaEng+" then
                    -- In explicit Local/LuaEng+ modes, a failed audit pauses instead of silently switching engines.
                    local StrictMode = EngineMode=="Local" or EngineMode=="LuaEng+"
                    local WasLocalFallback = Result.LocalFallback == true
                    local RemoteAlternative = not StrictMode and StockfishResult or nil
                    if RemoteAlternative and RemoteAlternative.Move
                    and RemoteAlternative.Move ~= UciMove
                    and ApplyUciToFen(Fen, RemoteAlternative.Move) then
                        Result = RemoteAlternative
                        UciMove = RemoteAlternative.Move
                        MoveSource = "Stockfish"
                        MoveNote = WasLocalFallback
                            and "RoBot rescue failed its reply audit; Stockfish recovered with a valid move"
                            or "RoBot board choice failed its reply audit; Stockfish move selected"
                    else
                        Configuration.Thinking = false
                        Configuration["Pending Move"] = nil
                        Configuration["Last FEN"] = nil
                        Configuration["Next Request"] = os.clock() + 1
                        Configuration["Board Sync Status"] = "local engine choice failed tactical audit"
                        Configuration.DisableAutoPlay("The selected Local/LuaEng+ move failed tactical verification and no verified alternative was available. Auto Play paused for safety.")
                        EngineLabel.Text = "SELECTED ENGINE MOVE REJECTED\nNo verified move was available in the selected engine mode. Auto Play paused."
                        return
                    end
                else
                    UciMove = Result.Move
                    MoveSource = "Stockfish"
                    MoveNote = "Stockfish tactical audit rejected alternate: " .. tostring(AuditNote)
                end
                SelectedLoss = nil
                OpponentReplyAnalysis = nil
                ShowmanshipClass = nil
                if WasSecondEngine then
                    Configuration["Second Engine Status"] = "local suggestion rejected by Stockfish tactical audit"
                end
            else
                OpponentReplyAnalysis = AuditResult
                if AuditNote and AuditNote ~= "GM tactical audit passed" then
                    MoveNote = AuditNote
                end
            end

            if Token ~= Configuration["Request Token"] or Closed or not Gui.Parent then
                return
            end
            if not IsPositionCurrent(Session, Fen) then
                Configuration.Thinking = false
                Configuration["Last FEN"] = nil
                return
            end
        end

        -- Final authority: ShadowMate tracks mate and blocks one-move mating threats.
        -- It cannot be chosen in the Autoplay dropdown; it supervises every selected engine.
        local ShadowOk, ShadowDecision = pcall(RunShadowMateCore, Fen, UciMove, Session, Result)
        if not ShadowOk or type(ShadowDecision) ~= "table" or ShadowDecision.Kind == "unverified" then
            -- A failed mate scan or thrown coordinator error is not evidence that
            -- the chosen move is safe. Stop rather than play through uncertainty.
            local ShadowError = not ShadowOk and tostring(ShadowDecision) or nil
            Configuration.Thinking = false
            Configuration["Pending Move"] = nil
            Configuration["Last FEN"] = nil
            Configuration["Next Request"] = os.clock() + 1
            Configuration["Board Sync Status"] = "ShadowMate immediate-mate scan incomplete"
            Configuration.Clear_Arrow()
            EngineLabel.Text = "SHADOWMATE CHECK INCOMPLETE\nThe immediate-mate scan could not be verified. Auto Play paused instead of guessing."
            Configuration.DisableAutoPlay("ShadowMate could not verify the immediate-mate scan. Auto Play paused; retry after the board scan is healthy. " .. string.sub(tostring(ShadowError or (ShadowDecision and ShadowDecision.Reason) or "no coordinator result"), 1, 110))
            return
        end
        local ForcedMateMove = ShadowDecision and ShadowDecision.Kind == "mate" and ShadowDecision.Move or nil
        local ForcedMateName = ShadowDecision and ShadowDecision.Name or nil
        if ForcedMateMove then
            UciMove = ForcedMateMove
            MoveSource = "ShadowMate · Mate"
            MoveNote = tostring(ForcedMateName or "immediate checkmate") .. " · verified legal mate in one"
            SelectedLoss = nil
            Result.Move = ForcedMateMove
            Result.Continuation = ForcedMateMove
            local RootTurn = Fen:match("%s([wb])%s")
            Result.Mate = RootTurn == "w" and 1 or -1
            Result.Evaluation = RootTurn == "w" and 50 or -50
            Result.MatingPattern = ForcedMateName
            Configuration["Mating Pattern Status"] = MoveNote
        elseif ShadowDecision and (ShadowDecision.Kind == "defense" or ShadowDecision.Kind == "resistance")
        and ShadowDecision.Move and ShadowDecision.Move ~= UciMove then
            UciMove = ShadowDecision.Move
            MoveSource = ShadowDecision.Kind == "defense" and "ShadowMate · Defense" or "ShadowMate · Resistance"
            MoveNote = ShadowDecision.Reason or (ShadowDecision.Kind == "defense" and "immediate opponent mate prevented" or "least-bad resistance to immediate mate")
            SelectedLoss = nil
            Result.Move = UciMove
            Result.Continuation = UciMove
            Result.Mate = nil
            Result.MatingPattern = ShadowDecision.Kind == "defense" and "immediate mate threat defense" or "best available resistance"
            Configuration["Mating Pattern Status"] = MoveNote
        else
            -- If the selected engine is already reporting a forced mate for us, keep
            -- its principal move; optional style layers may not replace a mating line.
            local Side = GetMateSide(Fen) or 1
            local MateForBot = tonumber(Result.Mate) and tonumber(Result.Mate) * Side or nil
            if MateForBot and MateForBot > 0 and Result.Move
            and SecondaryEngine.IsLegalMove(Fen, Result.Move) then
                UciMove = Result.Move
                MoveSource = "ShadowMate · Forced Line"
                MoveNote = "kept engine principal move · reported forced mate for side to move"
                SelectedLoss = nil
            end

            -- When badly behind, try verified automatic draw resources even without
            -- a cached MultiPV line: stalemate, dead position, 75 moves or fivefold.
            if Configuration["Use Endgame Draw Hunter"] and Configuration["Draw Hunt"]
            and Configuration.InaccuracyBrain.IsBadlyLosing(Result, Fen) then
                local DrawScanOk, DrawScan = pcall(RunEndgameDrawHunter, Fen, Session, UciMove)
                if DrawScanOk and type(DrawScan) == "table" then
                    Configuration["Draw Hunter Claim Hint"] = DrawScan.ClaimMove and {
                        Move=DrawScan.ClaimMove, Kind=DrawScan.ClaimKind, RequiresClaim=true, CapturedAt=os.clock()} or nil
                    if DrawScan.AutoDrawMove and SecondaryEngine.IsLegalMove(Fen, DrawScan.AutoDrawMove) then
                        UciMove = DrawScan.AutoDrawMove
                        MoveSource = "Draw Hunter · Automatic Draw"
                        MoveNote = DrawScan.Summary
                        SelectedLoss = nil
                        Result.Move = UciMove
                        Result.Continuation = UciMove
                        Result.Mate = nil
                        Configuration["Mating Pattern Status"] = "ShadowMate clear · Draw Hunter found automatic "..tostring(DrawScan.AutoDrawKind)
                    end
                end
            end

            local ScholarDefense, ScholarDefenseNote = FindScholarDefenseMove(Fen, UciMove)
            if ScholarDefense and ScholarDefense ~= UciMove then
                UciMove = ScholarDefense
                MoveSource = "Scholar Defense"
                MoveNote = ScholarDefenseNote or "Scholar's Mate threat stopped"
                SelectedLoss = nil
                Result.Move = ScholarDefense
                Result.Continuation = ScholarDefense
                Result.Mate = nil
                Result.MatingPattern = "Scholar's Mate defense"
                Configuration["Mating Pattern Status"] = MoveNote
            elseif IsScholarMatingThreat(Fen) then
                Configuration["Mating Pattern Status"] = "Scholar's Mate threat detected · selected move blocks it or no safe defense was found"
            elseif not Configuration["Mating Pattern Status"] or Configuration["Mating Pattern Status"] == "waiting for the first board scan" then
                Configuration["Mating Pattern Status"] = "no immediate Scholar's Mate pattern detected"
            end
        end

        if AssistantStatusLabel then
            AssistantStatusLabel.Text = "SHADOWMATE CORE · "..tostring(Configuration["ShadowMate Status"] or "tracking")
        end
        if MatingPatternLabel then MatingPatternLabel.Text = tostring(Configuration["Mating Pattern Status"] or "waiting") end

        if not SecondaryEngine.IsLegalMove(Fen, UciMove) or not IsPositionCurrent(Session, Fen) then
            Configuration.Thinking = false
            Configuration["Pending Move"] = nil
            Configuration["Last FEN"] = nil
            EngineLabel.Text = "FINAL TACTICAL CHECK FAILED\nSelected move was discarded; a fresh position search will run."
            return
        end

        Configuration.Thinking = false
        local From = Engine.algToIndex64(UciMove:sub(1, 2))
        local To = Engine.algToIndex64(UciMove:sub(3, 4))

        if From == nil or To == nil or From == To then
            Configuration["Last FEN"] = nil
            Configuration["Next Request"] = os.clock() + 1
            EngineLabel.Text = "Engine returned an unusable move."
            return
        end

        Configuration.Evaluation = Result.Evaluation
        Configuration.Continuation = Result.Continuation
        local MultiPVUsedLine = UpdateMultiPVMoveUsage(
            CloudData, Result.Move, UciMove, MoveSource, CloudError
        )
        local CurrentState = ParsePositionFen(Fen)
        local IsEpMove = CurrentState and IsEnPassantCapture(
            CurrentState,
            SquareToIndex(UciMove:sub(1, 2)),
            SquareToIndex(UciMove:sub(3, 4))
        ) or false

        local BotColor = Fen:match("%s([wb])%s")
        local BotSign = BotColor == "w" and 1 or (BotColor == "b" and -1 or nil)
        local ExpectedAfterEval = tonumber(Result.Evaluation)
        if ExpectedAfterEval ~= nil and BotSign ~= nil then
            ExpectedAfterEval = ExpectedAfterEval - BotSign * math.max(0, tonumber(SelectedLoss) or 0)
            if OpponentReplyAnalysis and tonumber(OpponentReplyAnalysis.Evaluation) ~= nil then
                ExpectedAfterEval = tonumber(OpponentReplyAnalysis.Evaluation)
            end
        else
            ExpectedAfterEval = nil
        end

        local PredictedReply, PredictionSource
        if Configuration["Opponent Modeling"] then
            PredictedReply, PredictionSource = SecondaryEngine._RC6.PredictOpponentReply(
                Fen, UciMove, Result, CloudData, OpponentReplyAnalysis
            )
        else
            PredictionSource = "opponent model disabled"
        end
        Configuration["Opponent Forecast UCI"] = PredictedReply
        Configuration["Opponent Forecast"] = PredictedReply
            and (PredictedReply .. " via " .. PredictionSource)
            or "No reply PV available"
        Configuration["Opponent Forecast Confidence"] = PredictedReply
            and SecondaryEngine._RC6.GetOpponentForecastConfidence() or "not available"
        local ThreePlyPreview = SecondaryEngine._RC6.BuildThreePlyPreview(
            UciMove, Result, CloudData, OpponentReplyAnalysis
        )
        local PredictiveEntries = SecondaryEngine._RC6.BuildPredictiveReplyCache(
            Fen, UciMove, Result, CloudData, OpponentReplyAnalysis, Session
        )
        Configuration["Stockfish Three Ply Preview"] = ThreePlyPreview
        UpdateStockfishEvalPanel(Result.Evaluation, Result.Mate, ThreePlyPreview)
        UpdateOpponentProfile(Session, Fen)

        Configuration["Pending Move"] = {
            From = From,
            To = To,
            Fen = Fen,
            Uci = UciMove,
            Promotion = UciMove:sub(5, 5),
            Source = MoveSource,
            EvaluationLoss = SelectedLoss,
            ShowmanshipClass = ShowmanshipClass,
            ShowmanshipLoss = ShowmanshipClass and SelectedLoss or nil,
            EnPassant = IsEpMove,
            ExpectedAfterEval = ExpectedAfterEval,
            OpponentColor = BotColor == "w" and "b" or "w",
            PredictedReply = PredictedReply,
            MultiPVLineRank = MultiPVUsedLine and MultiPVUsedLine.Rank or nil,
            MultiPVLineCount = CloudData and CloudData.LineCount or 0,
            MultiPVDepth = CloudData and CloudData.Depth or 0,
            MultiPVSelectedMove = MultiPVUsedLine and MultiPVUsedLine.Move or nil,
        }

        local EvalText
        if Result.Mate ~= nil then
            EvalText = "Mate: " .. tostring(Result.Mate)
        elseif Result.Evaluation ~= nil then
            EvalText = string.format("Eval: %+.2f", Result.Evaluation)
        else
            EvalText = "Evaluation unavailable"
        end

        local DetailText = IsEpMove and "\nEn passant capture" or ""
        if MoveSource == "Showmanship" and SelectedLoss then
            DetailText = DetailText .. string.format("\nContextual %s: -%.2f", tostring(ShowmanshipClass or "slip"), SelectedLoss)
        elseif MoveSource == "Humanization" and SelectedLoss then
            DetailText = DetailText .. string.format("\nHumanized pawn slip: -%.2f", SelectedLoss)
        elseif MoveSource == "Inaccuracy" and SelectedLoss then
            DetailText = DetailText .. string.format("\nControlled inaccuracy: -%.2f", SelectedLoss)
        elseif MoveSource == "Levy Sacrifice" then
            DetailText = "\n" .. tostring(MoveNote or "Levy-style sacrifice")
            if SelectedLoss and SelectedLoss > 0 then
                DetailText = DetailText .. string.format(" (eval cost %.2f)", SelectedLoss)
            end
        elseif MoveSource == "Draw Hunt" then
            DetailText = "\nDraw hunt: " .. tostring(MoveNote or "draw line")
        elseif MoveSource == "Zugzwang" then
            DetailText = "\nZugzwang plan: " .. tostring(MoveNote or "endgame mobility")
        elseif MoveSource == "Repetition" then
            DetailText = "\nRepetition plan: " .. tostring(MoveNote or "smart repeat strategy")
        elseif MoveSource == "RoBot" then
            DetailText = "\nRoBot selected the move: " .. tostring(MoveNote or Configuration["RoBot Status"])
        elseif MoveSource == "Second Engine" then
            DetailText = "\nSecond engine: " .. tostring(MoveNote or "local alpha-beta choice")
        elseif MoveSource == "Grandmaster Council" then
            DetailText = "\nCouncil: " .. tostring(MoveNote or Configuration["Council Status"] or "100 weighted ballots")
        elseif MoveNote then
            DetailText = "\n" .. tostring(MoveNote)
        end

        local DepthText = tostring(Result.Depth or Configuration["Current Depth"])
        local SecondStatus = tostring(Configuration["Second Engine Status"] or "not checked")
        local NativeStatus = tostring(Configuration["Native Engine Status"] or "not checked")
        local StockfishStatus = tostring(Configuration["Stockfish JSON Status"] or "not checked")
        EngineLabel.Text = "Engine: " .. MoveSource .. " | Depth: " .. DepthText .. "/" .. ENGINE_DEPTH
            .. " | " .. EvalText .. DetailText
            .. "\nMode: " .. tostring(Configuration["Engine Mode"] or "Auto")
            .. " · Picker: " .. string.sub(tostring(Configuration["Engine Selector Status"] or "waiting"), 1, 48)
            .. "\nSSB: " .. string.sub(tostring(Configuration["SSB Last Status"] or "waiting"),1,58)
            .. "\nStockfish: " .. string.sub(StockfishStatus, 1, 54)
            .. "\nProvider: " .. tostring(Configuration["Stockfish Last Provider"] or "none")
            .. " · " .. tostring(math.floor(tonumber(Configuration["Stockfish Last Latency Ms"]) or 0)) .. "ms"
            .. "\n" .. string.sub(Result.Continuation, 1, 42)
        if Configuration["Play Style"] == "Grandmaster Council" then
            EngineLabel.Text = EngineLabel.Text .. "\nCouncil: " .. tostring(Configuration["Council Status"] or "waiting")
        end

        SecondaryEngine._RC6.SetBestArrow(From, To, MoveSource)
        end)
        if not WorkerOk and Token == Configuration["Request Token"] then
            Configuration["Last Engine Error"] = string.sub(tostring(WorkerError), 1, 180)
            Configuration.Thinking = false
            Configuration["Pending Move"] = nil
            Configuration["Last FEN"] = nil
            Configuration["Next Request"] = os.clock() + 0.75
            pcall(function() Configuration.Clear_Arrow() end)
            pcall(function()
                EngineLabel.Text = "ENGINE WORKER ERROR · retrying\n" .. Configuration["Last Engine Error"]
            end)
            local WarnAt = tonumber(Configuration["Engine Worker Error Warn At"]) or 0
            if os.clock() >= WarnAt then
                Configuration["Engine Worker Error Warn At"] = os.clock() + 5
                warn("[MOVE ASSIST RC6] Engine worker recovered from: " .. Configuration["Last Engine Error"])
            end
        end
    end)
end

function Configuration.DisableAutoPlay(Message)
    Configuration["Auto Play"] = false
    Configuration["Auto Play Token"] = Configuration["Auto Play Token"] + 1
    CancelScheduledAutoPlay()
    Configuration["Auto Play Status"] = "stopped"
    Configuration["Auto Play Stop Reason"] = Message and string.gsub(tostring(Message), "[%c]+", " ") or "stopped"
    UpdateToggle()
    if Message then
        EngineLabel.Text = Message
    end
end

function Configuration.ScheduleAutoPlay(Pending)
    if Configuration["Play In Flight"] then return end
    local AutoToken = Configuration["Auto Play Token"]
    local ExistingPending = Configuration["Scheduled Pending"]
    if Configuration["Play Scheduled"] and ExistingPending == Pending
    and Configuration["Scheduled Auto Token"] == AutoToken then
        return
    end

    local ScheduleGeneration = (tonumber(Configuration["Schedule Generation"]) or 0) + 1
    Configuration["Schedule Generation"] = ScheduleGeneration
    Configuration["Play Scheduled"] = true
    Configuration["Scheduled Pending"] = Pending
    Configuration["Scheduled Auto Token"] = AutoToken
    Configuration["Auto Play Status"] = "enabled · move queued"
    UpdateToggle()

    task.spawn(function()
        local ScheduleWorkerOk, ScheduleWorkerError = pcall(function()
        local MoveDelay = math.clamp(tonumber(Pending.Delay) or tonumber(Configuration.Delay) or 0.25, 0, 15)
        if Configuration["LuaEng+ Bullet Mode"] == true
            and Configuration["Engine Mode"] == "LuaEng+" then
            MoveDelay = math.min(MoveDelay, 0.005)
        end
        task.wait(MoveDelay)

        if Configuration["Schedule Generation"] ~= ScheduleGeneration then return end
        Configuration["Play Scheduled"] = false
        Configuration["Scheduled Pending"] = nil

        if Closed or not Gui.Parent then
            return
        end
        if not Configuration["Auto Play"] or AutoToken ~= Configuration["Auto Play Token"] then
            return
        end
        if Configuration["Pending Move"] ~= Pending then
            return
        end

        local LatestSession = App.session
        if not LatestSession
        or LatestSession ~= Configuration["Last Session"]
        or not IsPositionCurrent(LatestSession, Pending.Fen) then
            Configuration["Pending Move"] = nil
            Configuration.Clear_Arrow()
            return
        end

        if Pending.Promotion and Pending.Promotion ~= "" then
            Configuration.DisableAutoPlay("Promotion move detected. Choose the promotion manually.")
            return
        end

        if Configuration["Play In Flight"] then return end
        Configuration["Play In Flight"] = true
        local Success, MoveResult = pcall(function()
            return App.onBoardMove(Pending.From, Pending.To, 0, true)
        end)
        Configuration["Play In Flight"] = false

        if not Success or MoveResult == false then
            Configuration["Pending Move"] = nil
            Configuration.Clear_Arrow()
            Configuration.DisableAutoPlay("Move was rejected by the game. Auto Play paused for safety.")
            Configuration["Last FEN"] = nil
            Configuration["Next Request"] = os.clock() + 1
            return
        end

        if Configuration["Pending Move"] == Pending then
            Configuration["Pending Move"] = nil
        end
        Configuration.Clear_Arrow()

        local NewFen = nil
        local TurnAdvanced = false
        for _ = 1, 35 do
            task.wait(0.1)
            if App.session ~= LatestSession then break end
            NewFen = GetFen(LatestSession)
            if NewFen and NewFen ~= Pending.Fen then break end
            local TurnOk, StillMyTurn = pcall(IsMyTurn, LatestSession)
            if TurnOk and StillMyTurn == false then
                TurnAdvanced = true
                break
            end
        end
        if App.session == LatestSession then
            NewFen = NewFen or GetFen(LatestSession)
            local Acknowledged = (NewFen ~= nil and NewFen ~= Pending.Fen) or TurnAdvanced
            if Acknowledged then
                Configuration.InaccuracyBrain.RecordShowmanshipApplied(Pending)
                Configuration["Board Sync Status"] = TurnAdvanced and "confirmed by turn change" or "confirmed by live FEN update"
                Configuration["Auto Play Status"] = "enabled · waiting for next turn"
                Configuration["Auto Play Stop Reason"] = nil
                UpdateToggle()
                if Pending.MultiPVLineRank and Pending.MultiPVSelectedMove then
                    SetMultiPVStatus(
                        "APPLIED CACHED LINE #" .. tostring(Pending.MultiPVLineRank),
                        Pending.MultiPVLineCount,
                        Pending.MultiPVDepth,
                        tostring(Pending.MultiPVSelectedMove) .. " · " .. tostring(Pending.Source)
                    )
                end
                if NewFen and NewFen ~= Pending.Fen then
                    CommitOpponentBaseline(Pending, NewFen)
                end
            elseif IsMyTurn(LatestSession) then
                Configuration["Board Sync Status"] = "no board acknowledgement; autoplay paused"
                Configuration.DisableAutoPlay("No board acknowledgement after 3.5 seconds. Auto Play paused to avoid duplicate moves.")
                Configuration["Last FEN"] = nil
                Configuration["Next Request"] = os.clock() + 1
            end
        end
        end)
        if not ScheduleWorkerOk then
            Configuration["Play Scheduled"] = false
            Configuration["Scheduled Pending"] = nil
            Configuration["Play In Flight"] = false
            Configuration["Pending Move"] = nil
            pcall(function() Configuration.Clear_Arrow() end)
            pcall(function()
                Configuration.DisableAutoPlay(
                    "Scheduled move worker failed; Auto Play paused to prevent a duplicate or incomplete move. "
                    .. string.sub(tostring(ScheduleWorkerError), 1, 110)
                )
            end)
            warn("[MOVE ASSIST RC6] Scheduled move worker stopped safely: " .. string.sub(tostring(ScheduleWorkerError), 1, 150))
        end
    end)
end

function Configuration.SetShowmanshipEnabled(Enabled)
    Configuration["Showmanship Mode"] = Enabled == true
    if not Configuration["Showmanship Mode"] then
        Configuration.InaccuracyBrain.SetShowmanshipStatus("disabled · legacy subtle humanization available")
    else
        Configuration["Showmanship State"] = nil
        Configuration.InaccuracyBrain.SetShowmanshipStatus("enabled · waiting for a safe midgame opportunity")
    end
    if ShowmanshipButton then
        ShowmanshipButton:SetState(Configuration["Showmanship Mode"])
        ShowmanshipButton.Text = Configuration["Showmanship Mode"] and "SHOWMANSHIP: ON" or "SHOWMANSHIP: OFF"
    end
    InvalidateAnalysis(false)
    return true
end

function Configuration.SetPredictivePremovesEnabled(Enabled)
    Configuration["Predictive Premoves"] = Enabled == true
    if not Configuration["Predictive Premoves"] then
        Configuration["Prediction Cache Generation"] = (tonumber(Configuration["Prediction Cache Generation"]) or 0) + 1
        Configuration["Predictive Reply Cache"] = nil
        Configuration["Prediction Cache Status"] = "disabled"
    else
        Configuration["Prediction Cache Status"] = "enabled · waiting for a validated PV"
    end
    if PredictivePremoveButton then
        PredictivePremoveButton:SetState(Configuration["Predictive Premoves"])
        PredictivePremoveButton.Text = Configuration["Predictive Premoves"] and "PREDICTIVE PREMOVES: ON · ALL LEGAL REPLIES" or "PREDICTIVE PREMOVES: OFF"
    end
    if PredictionStatusLabel then PredictionStatusLabel.Text = Configuration["Prediction Cache Status"] end
    InvalidateAnalysis(false)
    return true
end

function Configuration.SetAutoPlay(DesiredState)
    local WasActive = Configuration["Auto Play"] == true
    local Enabled
    if type(DesiredState) == "boolean" then
        Enabled = DesiredState
    else
        Enabled = not WasActive
    end
    if Enabled == WasActive then
        UpdateToggle()
        return false
    end
    local SelectedMode = Configuration["Engine Mode"] or "Auto"
    if SelectedMode ~= "Stockfish" and SelectedMode ~= "Local"
    and SelectedMode ~= "LuaEng+" and SelectedMode ~= "Auto" then
        SelectedMode = "Auto"
        Configuration["Engine Mode"] = "Auto"
    end
    InvalidateAnalysis(false)
    Configuration["Auto Play Driver"] = "Auto"

    Configuration["Engine Selector Enabled"] = SelectedMode == "Auto"
    Configuration["Use Second Engine"] = false
    Configuration["Auto Play"] = Enabled
    Configuration["Auto Play Stop Reason"] = nil
    Configuration["Auto Play Status"] = Enabled and "enabled · waiting for position" or "user stopped"
    if Enabled then
        Configuration["Next Request"] = 0
        Configuration["Last FEN"] = nil
    end
    UpdateToggle()
    UpdateSecondEngineButton()

    local DisplaySelectedMode = SelectedMode == "LuaEng+" and "LuaEng+" or SelectedMode
    if Configuration["Auto Play"] then
        if SelectedMode == "Auto" then
            Configuration["Engine Selector Status"] = "active · Stockfish → Local → LuaEng+"
            EngineLabel.Text = "AUTO PLAY: ON\nEngine: Auto · Stockfish → Local fallback → LuaEng+."
        else
            Configuration["Engine Selector Status"] = "active · explicit " .. DisplaySelectedMode .. " mode"
            EngineLabel.Text = "AUTO PLAY: ON\nEngine: " .. DisplaySelectedMode .. " · explicit mode; no silent fallback."
        end
    else
        Configuration["Engine Selector Status"] = "idle"
        EngineLabel.Text = "AUTO PLAY: OFF\nSelected engine remains " .. DisplaySelectedMode .. "."
    end
end

Connect(Toggle.Activated, function(Value)
    Configuration.SetAutoPlay(Value == true)
end)

Connect(SSBButton.Activated, function(Value)
    Configuration.SetSSBEnabled(Value == true)
end)

Connect(BookButton.Activated, function(Value)
    Configuration["Use Book"] = Value == true
    UpdateBookButton()
    InvalidateAnalysis(false)
    EngineLabel.Text = Configuration["Use Book"]
        and "Opening repertoire enabled.\nBranch-specific responses active."
        or "Opening repertoire disabled.\nStockfish chooses from move one."
end)

Connect(AnalyzeButton.Activated, function()
    InvalidateAnalysis(true)
    EngineLabel.Text = "Manual engine analysis requested."
end)

Connect(GambitButton.Activated, function()
    local Order = {"None", "Evans", "Alien", "Crimson Azure", "Gambit Mix"}
    local CurrentIndex = 1
    for Index, Name in ipairs(Order) do
        if Name == Configuration["Selected Gambit"] then
            CurrentIndex = Index
            break
        end
    end

    Configuration["Selected Gambit"] = Order[(CurrentIndex % #Order) + 1]
    UpdateGambitButton()
    InvalidateAnalysis(false)

    local Selected = Configuration["Selected Gambit"]
    if Selected == "None" then
        EngineLabel.Text = "Custom gambits off.\nGeneral book / Stockfish."
    elseif Selected == "Alien" then
        EngineLabel.Text = "Alien Gambit selected.\nCaro-Kann tactical try; objectively risky."
    elseif Selected == "Crimson Azure" then
        EngineLabel.Text = "Crimson Azure selected.\nScotch Gambit-family line; engine takes over on deviations."
    elseif Selected == "Gambit Mix" then
        EngineLabel.Text = "Gambit Mix selected.\nAdaptive/Sharp book chooses matching branches: Danish, Morra, Goring, Scotch, Wing, Staunton, From's, Schliemann, Rousseau, Ponziani, Blumenfeld, Cochrane, Jerome, Tennison, Marshall, Milner-Barry, Albin, Latvian, Elephant, Stafford, Falkbeer, Halloween, Englund, Benko and Budapest."
    else
        EngineLabel.Text = "Evans Gambit selected.\n1.e4 e5 2.Nf3 Nc6 3.Bc4 Bc5 4.b4"
    end
end)

Connect(PlayStyleButton.Activated, function()
    local CurrentIndex = 1
    for Index, Name in ipairs(PlayStyleOrder) do
        if Name == Configuration["Play Style"] then
            CurrentIndex = Index
            break
        end
    end

    local Selected = PlayStyleOrder[(CurrentIndex % #PlayStyleOrder) + 1]
    Configuration["Play Style"] = Selected
    RollMatchSettings()
    UpdatePlayStyleButton()
    UpdateGrandmasterButton()
    InvalidateAnalysis(false)

    local Style = PlayStyles[Selected]
    EngineLabel.Text = "STYLE: " .. Selected
        .. "\n" .. Style.Description
        .. "\nDepth: " .. tostring(Configuration["Current Depth"])
        .. " / 15 (approximate preset, not a guaranteed Elo)."
end)

Connect(InaccuracyButton.Activated, function(Value)
    Configuration["Inaccuracy Mode"] = Value == true
    UpdateInaccuracyButton()
    InvalidateAnalysis(false)
    EngineLabel.Text = Configuration["Inaccuracy Mode"]
        and "Inaccuracy mode ON.\nUses cached lines or RoBot's local legal-move reply search."
        or "Inaccuracy mode OFF.\nNormal best-move selection."
    UpdatePerformanceButton()
end)

Connect(InaccuracyRateButton.Activated, function()
    local Rates = {15, 30, 45, 60, 75, 90, 94, 100, 500}
    local CurrentIndex = 1
    for Index, Rate in ipairs(Rates) do
        if Rate == Configuration["Inaccuracy Rate"] then
            CurrentIndex = Index
            break
        end
    end
    Configuration["Inaccuracy Rate"] = Rates[(CurrentIndex % #Rates) + 1]
    Configuration["Inaccuracy Rate Manual"] = true
    RollMatchSettings()
    UpdateInaccuracyRateButton()
    UpdateInaccuracyProfileButton()
    UpdatePerformanceButton()
    InvalidateAnalysis(false)
    if Configuration["Inaccuracy Rate"] >= 500 then
        EngineLabel.Text = "RATE 500%: HIGH INTENSITY\nAttempts every eligible turn; Wild loss band (0.80-1.40).\n78-90 is an approximate style, not guaranteed accuracy."
    else
        EngineLabel.Text = "Inaccuracy attempt chance: " .. Configuration["Inaccuracy Rate"] .. "%"
    end
end)

Connect(HumanizationButton.Focused, function()
    HumanizationButton.Text = tostring(Configuration["Showmanship Trigger"] or 34)
end)

Connect(HumanizationButton.FocusLost, function()
    local Raw = tostring(HumanizationButton.Text or "")
    Raw = string.gsub(Raw, "%%", "")
    Raw = string.gsub(Raw, "%s+", "")
    local Rate = tonumber(Raw)
    if Rate == nil or Rate < 0 or Rate > 100 then
        UpdateHumanizationButton()
        EngineLabel.Text = "SHOWMANSHIP INPUT INVALID\nEnter a whole-number trigger percentage from 0 to 100."
        return
    end
    Rate = math.clamp(math.floor(Rate + 0.5), 0, 100)
    Configuration["Showmanship Trigger"] = Rate
    UpdateHumanizationButton()
    InvalidateAnalysis(false)
    EngineLabel.Text = Rate > 0
        and ("Contextual showmanship trigger: " .. tostring(Rate) .. "%. Position safety, game phase and candidate loss determine the move.")
        or "Contextual showmanship trigger OFF. No deliberate showmanship events will be selected."
end)

Connect(ShowmanshipButton.Activated, function(Value)
    Configuration.SetShowmanshipEnabled(Value == true)
    EngineLabel.Text = Configuration["Showmanship Mode"]
        and "CONTEXTUAL SHOWMANSHIP ON\nCandidate choice uses board safety, game phase, opponent replies and measured evaluation loss."
        or "CONTEXTUAL SHOWMANSHIP OFF\nLegacy subtle-slip mode remains available."
end)

Connect(PredictivePremoveButton.Activated, function(Value)
    Configuration.SetPredictivePremovesEnabled(Value == true)
    EngineLabel.Text = Configuration["Predictive Premoves"]
        and "PREDICTIVE PREMOVES ON\nMaps every legal opponent reply after our move and caches one legal response per exact resulting position. Uses normal search on deviations."
        or "PREDICTIVE PREMOVES OFF\nEvery turn uses normal live engine analysis."
end)

Connect(InaccuracyProfileButton.Activated, function()
    local Profiles = {"Random", "Surgical", "Elite", "Mild", "Balanced", "Spicy", "Loose", "Wild", "Beginner"}
    local CurrentIndex = 1
    for Index, Profile in ipairs(Profiles) do
        if Profile == Configuration["Inaccuracy Profile"] then
            CurrentIndex = Index
            break
        end
    end
    Configuration["Inaccuracy Profile"] = Profiles[(CurrentIndex % #Profiles) + 1]
    RollMatchSettings()
    UpdateInaccuracyProfileButton()
    InvalidateAnalysis(false)
    EngineLabel.Text = "Loss profile: " .. Configuration["Inaccuracy Profile"]
        .. "\nPlay-quality band: " .. tostring(Configuration["Active Performance Target"])
end)

Connect(PerformanceButton.Activated, function()
    local Targets = {"Random", "70-78", "78-84", "84-90", "90-94", "96-98", "98-100"}
    local CurrentIndex = 1
    for Index, Target in ipairs(Targets) do
        if Target == Configuration["Performance Target"] then
            CurrentIndex = Index
            break
        end
    end

    Configuration["Performance Target"] = Targets[(CurrentIndex % #Targets) + 1]
    Configuration["Inaccuracy Rate Manual"] = false
    RollMatchSettings(true)
    UpdatePerformanceButton()
    InvalidateAnalysis(false)
    EngineLabel.Text = "PLAY-QUALITY BAND: " .. Configuration["Active Performance Target"]
        .. "\nCandidate attempt chance: " .. tostring(Configuration["Inaccuracy Rate"])
        .. "%. This is move-selection tuning, not a guaranteed game-site accuracy score."
end)

Connect(GrandmasterButton.Activated, function(Value)
    Configuration["Grandmaster Mode"] = Value == true
    Configuration["GM Tactical Audit"] = Configuration["Grandmaster Mode"]
    RollMatchSettings()
    UpdateGrandmasterButton()
    InvalidateAnalysis(false)

    if Configuration["Grandmaster Mode"] then
        EngineLabel.Text = "GM THINK ON.\nStockfish provider pool, max depth 18 + tactical audit.\nInaccuracy RATE still applies."
    else
        EngineLabel.Text = "GM THINK OFF.\nRandom depth presets restored."
    end
end)

Connect(DrawHuntButton.Activated, function(Value)
    Configuration["Draw Hunt"] = Value == true
    UpdateDrawHuntButton()
    InvalidateAnalysis(false)
    EngineLabel.Text = Configuration["Draw Hunt"]
        and "Draw Hunt ON.\nLooks for stalemate / draw routes when badly behind."
        or "Draw Hunt OFF.\nNormal move selection."
end)

Connect(ZugzwangButton.Activated, function(Value)
    Configuration["Zugzwang Hunt"] = Value == true
    UpdateZugzwangButton()
    Configuration["Zugzwang Status"] = Configuration["Zugzwang Hunt"]
        and "enabled; waiting for an endgame" or "disabled"
    InvalidateAnalysis(false)
    EngineLabel.Text = Configuration["Zugzwang Hunt"]
        and "Zugzwang Hunt ON.\nChecks low-mobility endgames and zugzwang pressure."
        or "Zugzwang Hunt OFF.\nNormal engine candidate selection."
end)

Connect(RepetitionButton.Activated, function(Value)
    Configuration["Repetition Strategy"] = Value == true
    UpdateRepetitionButton()
    Configuration["Repetition Status"] = Configuration["Repetition Strategy"]
        and "repetition strategy enabled" or "repetition strategy disabled"
    InvalidateAnalysis(false)
    EngineLabel.Text = Configuration["Repetition Strategy"]
        and "Smart Repeats ON.\nSeek draws when worse; avoid repeats when ahead."
        or "Smart Repeats OFF.\nNo repetition-aware candidate preference."
end)

Connect(SecondEngineButton.Activated, function()
    UpdateSecondEngineButton()
    local DisplayEngineMode = tostring(Configuration["Engine Mode"] or "Auto")
    EngineLabel.Text = "ENGINE MODE: " .. DisplayEngineMode
        .. "\nStockfish = hosted blitz/rapid engine; Local = JSON-failure fallback; LuaEng+ = native bullet engine; Auto = Stockfish → Local → LuaEng+."
        .. "\nExplicit modes do not silently change engines."
end)

Connect(FiveEngineButton.Activated, function(Value)
    Configuration["Use Five Specialists"] = Value == true
    if not Configuration["Use Five Specialists"] then
        Configuration["Five Specialist Scores"]=nil
        Configuration["Five Specialist Status"]="disabled"
    end
    UpdateFiveEngineButton()
    InvalidateAnalysis(false)
    EngineLabel.Text=Configuration["Use Five Specialists"]
        and "Five specialist evaluators ON.\nWill cross-check material, king safety, pawns, mobility and tactics."
        or "Five specialist evaluators OFF.\nStockfish and local alpha-beta search remain active."
end)

Connect(AssistantAutoButton.Activated, function(Value)
    Configuration["Assistant Auto Analysis"] = Value == true
    SavePersistentSettings()
    AssistantAutoButton.Text = Value and "AUTO ANALYSIS: ON" or "AUTO ANALYSIS: OFF"
    Configuration["Assistant Engines Status"] = Value and "automatic board analysis enabled" or "automatic board analysis disabled"
end)
Connect(TacticalScoutButton.Activated, function(Value)
    Configuration["Use Tactical Scout"] = Value == true
    SavePersistentSettings()
    TacticalScoutButton.Text = Value and "TACTICAL SCOUT: ON" or "TACTICAL SCOUT: OFF"
    Configuration["Assistant Engines Status"] = Value and "Tactical Scout enabled" or "Tactical Scout disabled"
end)
Connect(OpponentReaderButton.Activated, function(Value)
    Configuration["Use Opponent Reader"] = Value == true
    SavePersistentSettings()
    OpponentReaderButton.Text = Value and "OPPONENT READER: ON" or "OPPONENT READER: OFF"
end)
Connect(DefenseGuardButton.Activated, function(Value)
    Configuration["Use Defense Guard"] = Value == true
    SavePersistentSettings()
    DefenseGuardButton.Text = Value and "DEFENSE GUARD: ON" or "DEFENSE GUARD: OFF"
end)
Connect(DrawHunterButton.Activated, function(Value)
    Configuration["Use Endgame Draw Hunter"] = Value == true
    SavePersistentSettings()
    DrawHunterButton.Text = Value and "DRAW HUNTER: ON" or "DRAW HUNTER: OFF"
end)
Connect(HintEngineButton.Activated, function(Value)
    Configuration["Use Hint Engine"] = Value == true
    SavePersistentSettings()
    HintEngineButton.Text = Value and "HINT ENGINE: ON" or "HINT ENGINE: OFF"
end)

Connect(AssistantRunButton.Activated, function()
    local ScanGeneration = (tonumber(Configuration["Assistant Scan Generation"]) or 0) + 1
    Configuration["Assistant Scan Generation"] = ScanGeneration
    Configuration["Assistant Scan Busy"] = true
    AssistantRunButton.Text = "ASSISTANTS: SCANNING"
    task.spawn(function()
        local Session = App.session
        if not Session or Session.kind ~= "online" or Session.over then
            if Configuration["Assistant Scan Generation"] == ScanGeneration then
                AssistantRunButton.Text = "ASSISTANTS: NO ONLINE BOARD"
                AssistantResultsLabel.Text = "Start an online game before scanning a live board."
                Configuration["Assistant Scan Busy"] = false
            end
            return
        end
        local Ok, Fen = pcall(GetFen, Session)
        if not Ok or type(Fen) ~= "string" or Fen == "" then
            if Configuration["Assistant Scan Generation"] == ScanGeneration then
                AssistantRunButton.Text = "ASSISTANTS: BOARD ERROR"
                AssistantResultsLabel.Text = "Could not read the live FEN. No advice was generated."
                Configuration["Assistant Scan Busy"] = false
            end
            return
        end
        local OkScan, Data = pcall(SecondaryEngine.RunAssistantEngineSuite, Fen, Session, nil)
        local StillCurrent = false
        pcall(function()
            StillCurrent = App.session == Session and not Session.over and GetFen(Session) == Fen
        end)
        if Configuration["Assistant Scan Generation"] ~= ScanGeneration then return end
        if not OkScan or type(Data) ~= "table" then
            AssistantRunButton.Text = "ASSISTANTS: ERROR"
            AssistantResultsLabel.Text = "Assistant scan failed · " .. string.sub(tostring(Data),1,140)
            Configuration["Assistant Scan Busy"] = false
            return
        end
        if not StillCurrent or not CommitAssistantEngineResults(Fen, Session, Data) then
            AssistantRunButton.Text = "ASSISTANTS: BOARD CHANGED"
            AssistantResultsLabel.Text = "The board changed during analysis. Run a fresh scan for current advice."
            Configuration["Assistant Scan Busy"] = false
            return
        end
        Configuration["Assistant Last Analysis FEN"] = Fen
        Configuration["Assistant Last Analysis Session"] = Session
        local Tactical = Data.TacticalScout or {}
        local Opponent = Data.OpponentReader or {}
        local Defense = Data.DefenseGuard or {}
        local Draw = Data.DrawHunter or {}
        local Hint = Data.HintEngine or {}
        local Top = table.concat(Hint.TopMoves or {}, ", ")
        AssistantRunButton.Text = "ASSISTANTS: COMPLETE"
        AssistantResultsLabel.Text = string.format(
            "SHADOWMATE: %s\nTACTICAL SCOUT: %d legal moves · %d forcing candidates\nOPPONENT READER: %s\nDEFENSE GUARD: %s\nDRAW HUNTER: %s\nHINT: %s\nTOP CANDIDATES: %s",
            tostring(Configuration["ShadowMate Status"] or "tracking"),
            tonumber(Tactical.Scanned) or 0, tonumber(Tactical.ForcingCount) or 0,
            tostring(Opponent.Summary or Opponent.Error or "not run"),
            tostring(Defense.Reason or Defense.Error or "no immediate mate threat"),
            tostring(Draw.Summary or Draw.Error or "not run"),
            tostring(Hint.Reason or Hint.Error or "not run"),
            Top ~= "" and Top or "none")
        Configuration["Assistant Engines Status"] = "complete · " .. tostring(Data.SuggestedMove or "no suggestion")
        if AssistantStatusLabel then AssistantStatusLabel.Text = "SHADOWMATE CORE · " .. tostring(Configuration["ShadowMate Status"] or "tracking") end
        Configuration["Assistant Scan Busy"] = false
    end)
end)

Connect(MatingPatternButton.Activated, function()
    MatingPatternButton.Text = "MATING TEST: RUNNING"
    task.spawn(function()
        local Ok, Data = pcall(SecondaryEngine.RunMatingPatternDiagnostics)
        if not Ok or type(Data) ~= "table" then
            Configuration["Mating Pattern Status"] = "diagnostics failed · " .. string.sub(tostring(Data), 1, 90)
            MatingPatternButton.Text = "MATING TEST: ERROR"
        else
            Configuration["Mating Pattern Status"] = string.format(
                "Scholar's Mate %s · Nf6 trap %s · defense %s",
                Data.ScholarMateFound and "detected" or "FAILED",
                Data.Nf6BlunderRecognized and "recognized" or "FAILED",
                Data.DefensiveReplyBlocksMate and "found" or "FAILED"
            )
            MatingPatternButton.Text = Data.Passed and "MATING TEST: PASS" or "MATING TEST: FAIL"
        end
        if MatingPatternLabel then MatingPatternLabel.Text = Configuration["Mating Pattern Status"] end
        EngineLabel.Text = "MATING-PATTERN DIAGNOSTICS\n" .. tostring(Configuration["Mating Pattern Status"])
    end)
end)

Connect(NNUERefreshButton.Activated, function()
    local Status, Failure=RefreshNNUEStatus()
    NNUERefreshButton.Text=Failure and "NNUE STATUS: ERROR" or "NNUE STATUS: CHECKED"
    EngineLabel.Text="NNUE STATUS\n"..tostring(Configuration["NNUE Status"])
        .."\nValidation: "..(Status and Status.Model and Status.Model.WeightsValid and "PASS" or "FAIL / unavailable")
        .."\nFallback: classical evaluator remains available."
end)

Connect(RobotSelfTestButton.Activated, function()
    RobotSelfTestButton.Text = "ROBOT SELF-TEST: RUNNING"
    task.spawn(function()
        local Ok, Report = pcall(SecondaryEngine.RunPerftSuite, 3)
        if not Ok or type(Report) ~= "table" then
            Configuration["RoBot Perft Status"] = "FAILED · " .. string.sub(tostring(Report), 1, 70)
            RobotSelfTestButton.Text = "ROBOT SELF-TEST: FAILED"
            EngineLabel.Text = "ROBOT SELF-TEST FAILED\n" .. tostring(Report)
            return
        end
        local PassedPositions = 0
        for _, Position in ipairs(Report.Positions or {}) do
            if Position.Passed then PassedPositions = PassedPositions + 1 end
        end
        local PassedSpecial, TotalSpecial = 0, 0
        for _, Passed in pairs(Report.SpecialCases or {}) do
            TotalSpecial = TotalSpecial + 1
            if Passed then PassedSpecial = PassedSpecial + 1 end
        end
        local Summary = string.format("%d/%d positions · %d/%d edge/search checks · depth %d",
            PassedPositions, #(Report.Positions or {}), PassedSpecial, TotalSpecial,
            Report.MaxDepth or 3)
        Configuration["RoBot Perft Status"] = Summary
        RobotSelfTestButton.Text = Report.Passed and "ROBOT SELF-TEST: PASS" or "ROBOT SELF-TEST: FAIL"
        EngineLabel.Text = (Report.Passed and "ROBOT LEGAL-MOVE TESTS PASSED\n" or "ROBOT LEGAL-MOVE TESTS FAILED\n") .. Summary
        if not Report.Passed then
            for _, Position in ipairs(Report.Positions or {}) do
                if not Position.Passed then
                    for _, DepthResult in ipairs(Position.Depths or {}) do
                        if not DepthResult.Passed then
                            EngineLabel.Text = EngineLabel.Text .. string.format(
                                "\n%s d%d expected %d got %d", Position.Name,
                                DepthResult.Depth, DepthResult.Expected, DepthResult.Actual)
                            break
                        end
                    end
                end
            end
        end
    end)
end)

Connect(Configuration.SyzygyButton.Activated, function(Value)
    Configuration["Use Syzygy Tablebase"] = Value == true
    UpdateSyzygyButton()
    Configuration["Syzygy Status"] = Configuration["Use Syzygy Tablebase"]
        and "enabled · probes <=7-piece endings" or "disabled by user"
    EngineLabel.Text = "SYZYGY TABLEBASE " .. (Configuration["Use Syzygy Tablebase"] and "ON" or "OFF")
        .. "\nUses WDL/DTZ tablebase moves only after a local legal-move check."
end)

Connect(Configuration.EcosystemLabButton.Activated, function()
    Configuration.EcosystemLabButton.Text = "GATE RUNNING..."
    task.spawn(function()
        local gateOK, gateReport = pcall(SecondaryEngine.RunReleaseGate, {
            PerftDepth=3,
            Fuzz={Games=6,MaxPlies=64,Seed=20261229},
            Benchmark={Depth=3,NodeLimit=8000,TimeLimitMs=400},
            NNUEPlies=72,
            Independent={Depth=2,NodeLimit=2500,TimeLimitMs=180},
            Tactical={Depth=2,MaxCandidates=4,NodeLimit=1500,TimeLimitMs=100},
        })
        local selfPlayOK, selfPlay = pcall(SecondaryEngine.RunSelfPlay, {
            MaxPlies=16, Depth=1, NodeLimit=1000, TimeLimitMs=60,
        })
        local nnue=SecondaryEngine.GetNNUEStatus()
        RefreshNNUEStatus(nnue)
        local gatePass=gateOK and type(gateReport)=="table" and gateReport.Passed==true
        local fuzzPass=false
        if gateOK and type(gateReport)=="table" then
            for _,test in ipairs(gateReport.Tests or {}) do
                if test.Name=="deterministic-state-fuzz" then fuzzPass=test.Passed==true end
            end
        end
        local benchPass=false
        if gateOK and type(gateReport)=="table" then
            for _,test in ipairs(gateReport.Tests or {}) do
                if test.Name=="search-legality-benchmark" then benchPass=test.Passed==true end
            end
        end
        local perftPass=false
        if gateOK and type(gateReport)=="table" then
            for _,test in ipairs(gateReport.Tests or {}) do
                if test.Name=="perft-regressions" then perftPass=test.Passed==true end
            end
        end
        local selfPlayPass=selfPlayOK and type(selfPlay)=="table" and type(selfPlay.Samples)=="table"
        local selfPlayCompleted=selfPlayPass and selfPlay.Result~="*"
        Configuration["Ecosystem Lab Status"] = string.format(
            "Gate:%s · Perft:%s · Fuzz:%s · Bench:%s · NNUE:%s · Self-play:%s · Samples:%d",
            gatePass and "PASS" or "FAIL", perftPass and "PASS" or "FAIL",
            fuzzPass and "PASS" or "FAIL", benchPass and "LEGALITY" or "FAIL",
            (nnue.Enabled and nnue.IncrementalUpdatesImplemented) and "ON" or "OFF",
            selfPlayCompleted and "DONE" or (selfPlayPass and "PARTIAL" or "FAIL"),
            selfPlayPass and #selfPlay.Samples or 0
        )
        if selfPlayPass and SharedEnv then
            local pgn=SecondaryEngine.ExportPGN(selfPlay,{Event="Move Assist Lab Self-Play"})
            pcall(function()
                SharedEnv.MOVE_ASSIST_LAST_PGN=pgn
            end)
            -- Unfinished (* result) fragments are not promoted to supervised labels.
            if selfPlay.Result~="*" then
                local data=rawget(SharedEnv,"MOVE_ASSIST_TRAINING_DATA")
                if type(data)~="table" then data={} end
                for _,sample in ipairs(selfPlay.Samples) do
                    data[#data+1]=sample
                    while #data>500 do table.remove(data,1) end
                end
                pcall(function()
                    SharedEnv.MOVE_ASSIST_TRAINING_DATA=data
                end)
            end
        end
        local tournamentOK,tournament=pcall(SecondaryEngine.RunTournament,{
            Games=2,MaxPlies=24,TotalTimeLimitMs=8000,
            A={Depth=1,NodeLimit=1400,TimeLimitMs=75},
            B={Depth=1,NodeLimit=1400,TimeLimitMs=75},
            Elo0=-25,Elo1=25,DrawRate=0.5,
        })
        local tournamentPass=tournamentOK and type(tournament)=="table"
            and tournament.IndependentImplementation==true and (tournament.VerifiedMoves or 0)>0
        local tournamentStatus=tournamentPass and string.format("PASS · %d legal moves",tournament.VerifiedMoves)
            or "NOT VERIFIED · "..string.sub(tostring(tournament),1,60)
        Configuration.EcosystemLabButton.Text = (gatePass and selfPlayCompleted and tournamentPass)
            and "GATE: PASS" or ((gatePass and selfPlayPass and tournamentPass) and "GATE: PARTIAL" or "GATE: CHECK")
        EngineLabel.Text = "MOVE ASSIST RELEASE GATE\n" .. Configuration["Ecosystem Lab Status"]
            .. "\nBenchmark: legality/search telemetry only; no strength proof."
            .. "\nNNUE: " .. tostring(nnue.Version)
            .. "\nRelease gate: " .. (gatePass and "local checks passed" or "failed / incomplete")
            .. "\nNNUE accumulator: " .. ((nnue.Enabled and nnue.IncrementalUpdatesImplemented) and "incremental" or "classical fallback")
            .. "\nIndependent A/B: " .. tournamentStatus
            .. "\nSPRT API: MOVE_ASSIST_ENGINE_API.RunTournament(options)"
    end)
end)

Connect(MultiPVButton.Activated, function(Value)
    Configuration["Use MultiPV"] = Value == true
    UpdateMultiPVButton()
    if Configuration["Use MultiPV"] then
        SetMultiPVStatus("enabled · waiting for next position", 0, 0, "not yet used")
    else
        SetMultiPVStatus("disabled by user", 0, 0, "not used")
    end
    InvalidateAnalysis(false)
    EngineLabel.Text = Configuration["Use MultiPV"]
        and "MultiPV enabled.\nRequesting up to five cached candidate lines."
        or "MultiPV disabled.\nOnly primary engine and local second engine remain."
end)

Connect(OpponentModelButton.Activated, function(Value)
    Configuration["Opponent Modeling"] = Value == true
    if not Configuration["Opponent Modeling"] then
        Configuration["Opponent Eval Baseline"] = nil
        Configuration["Opponent Forecast"] = "Model paused"
        Configuration["Opponent Forecast UCI"] = nil
        Configuration["Opponent Forecast Confidence"] = "not available"
        ProfileLabel.Text = "Opponent model paused\nNo eval grades or forecasts"
    end
    UpdateOpponentModelButton()
    InvalidateAnalysis(false)
    EngineLabel.Text = Configuration["Opponent Modeling"]
        and "Opponent model ON.\nTracks eval swing and predicts a PV reply."
        or "Opponent model OFF.\nNo eval grading or reply forecasts."
end)

Connect(ProfileButton.Activated, function()
    local Session = App.session
    if Session and Session.kind == "online" then
        local Fen = GetFen(Session)
        if Fen then
            UpdateOpponentProfile(Session, Fen)
        else
            ProfileLabel.Text = "Opponent: Unknown\nPosition unavailable."
        end
    else
        ProfileLabel.Text = "Opponent: Unknown\nNo active online game."
    end
end)

Connect(Close.Activated, function()
    Configuration.DisableAutoPlay("Auto Play stopped manually from Orion UI.")
    Panel.Visible = false
    FloatingToggle.BackgroundColor3 = Color3.fromRGB(68, 78, 102)
end)

Configuration.IslandFrameCount = 0
Configuration.IslandWindowStart = os.clock()
Connect(RunService.RenderStepped, function()
    Configuration.IslandFrameCount = Configuration.IslandFrameCount + 1
end)

task.spawn(function()
    while not Closed and Gui and Gui.Parent do
        task.wait(0.5)
        local Now = os.clock()
        local Elapsed = math.max(0.05, Now - Configuration.IslandWindowStart)
        local FPS = math.floor(Configuration.IslandFrameCount / Elapsed + 0.5)
        Configuration.IslandFrameCount = 0
        Configuration.IslandWindowStart = Now

        local Ping = nil
        pcall(function()
            local Item = Stats.Network.ServerStatsItem["Data Ping"]
            if Item then Ping = tonumber(Item:GetValue()) end
        end)

        local IsAuto = Configuration["Auto Play"] == true
        local EngineName = IsAuto and "AUTO PICKER" or "MOVE ASSIST"
        local PingText = Ping and (tostring(math.floor(Ping + 0.5)) .. " ms") or "-- ms"
        FloatingToggle.Text = string.format("♟ %s  ·  %d FPS  ·  %s", EngineName, FPS, PingText)
        FloatingToggle.TextSize = 9
        if IsAuto then
            FloatingToggle.BackgroundColor3 = Color3.fromRGB(39, 75, 67)
        elseif Panel.Visible then
            FloatingToggle.BackgroundColor3 = Color3.fromRGB(43, 48, 61)
        else
            FloatingToggle.BackgroundColor3 = Color3.fromRGB(68, 78, 102)
        end
    end
end)

task.spawn(function()
    while not Closed and Gui.Parent do
        task.wait(math.clamp(tonumber(Configuration["Board Poll Interval"]) or 0.01, 0.01, 0.05))
        local IterationOk, IterationError = pcall(function()
        local Session = App.session
        local PolledFen = nil
        if Session and Session.kind == "online" and not Session.over then
            local ReadOk, ReadFen = pcall(GetFen, Session)
            if ReadOk and type(ReadFen) == "string" and ReadFen ~= "" then
                PolledFen = ReadFen
                local SnapshotTime = os.clock()
                local CommonSnapshot = {Fen=PolledFen, Session=Session, CapturedAt=SnapshotTime}
                Configuration["Engine Board Poll Count"] = (tonumber(Configuration["Engine Board Poll Count"]) or 0) + 1

                Configuration["Engine Board Snapshots"] = {
                    Stockfish=table.clone(CommonSnapshot),
                    Local=table.clone(CommonSnapshot),
                    LuaEngPlus=table.clone(CommonSnapshot),
                    ShadowMate=table.clone(CommonSnapshot),
                    TacticalScout=table.clone(CommonSnapshot),
                    OpponentReader=table.clone(CommonSnapshot),
                    DefenseGuard=table.clone(CommonSnapshot),
                    DrawHunter=table.clone(CommonSnapshot),
                    HintEngine=table.clone(CommonSnapshot),
                }

                local IsAssistantTurn = false
                pcall(function() IsAssistantTurn = IsMyTurn(Session) == true end)
                if Configuration["Assistant Auto Analysis"] and IsAssistantTurn
                and not Configuration.Thinking and not Configuration["Assistant Scan Busy"]
                and (PolledFen ~= Configuration["Assistant Last Analysis FEN"]
                    or Session ~= Configuration["Assistant Last Analysis Session"])
                and SnapshotTime >= (tonumber(Configuration["Assistant Next Auto Scan"]) or 0) then
                    Configuration["Assistant Scan Busy"] = true
                    Configuration["Assistant Scan Generation"] = (tonumber(Configuration["Assistant Scan Generation"]) or 0) + 1
                    local ScanGeneration = Configuration["Assistant Scan Generation"]
                    Configuration["Assistant Next Auto Scan"] = SnapshotTime + 0.15
                    local ScanFen, ScanSession = PolledFen, Session
                    task.spawn(function()
                        local ScanOk, ScanData = pcall(SecondaryEngine.RunAssistantEngineSuite, ScanFen, ScanSession, nil)
                        local StillCurrent = false
                        pcall(function()
                            StillCurrent = App.session == ScanSession and not ScanSession.over and GetFen(ScanSession) == ScanFen
                        end)
                        if ScanOk and type(ScanData) == "table" and StillCurrent
                        and Configuration["Assistant Scan Generation"] == ScanGeneration
                        and CommitAssistantEngineResults(ScanFen, ScanSession, ScanData) then
                            Configuration["Assistant Last Analysis FEN"] = ScanFen
                            Configuration["Assistant Last Analysis Session"] = ScanSession
                            local Tactical = ScanData.TacticalScout or {}
                            local Opponent = ScanData.OpponentReader or {}
                            local Defense = ScanData.DefenseGuard or {}
                            local Draw = ScanData.DrawHunter or {}
                            local Hint = ScanData.HintEngine or {}
                            if AssistantResultsLabel then
                                AssistantResultsLabel.Text = string.format(
                                    "AUTO BOARD ANALYSIS · fresh position\nTACTICAL SCOUT: %d moves · %d forcing candidates\nOPPONENT READER: %s\nDEFENSE GUARD: %s\nDRAW HUNTER: %s\nHINT: %s · %s",
                                    tonumber(Tactical.Scanned) or 0, tonumber(Tactical.ForcingCount) or 0,
                                    tostring(Opponent.Summary or Opponent.Error or "not run"),
                                    tostring(Defense.Reason or Defense.Error or "no immediate mate threat"),
                                    tostring(Draw.Summary or Draw.Error or "not run"),
                                    tostring(Hint.Move or ScanData.SuggestedMove or "none"),
                                    tostring(Hint.Reason or "candidate advice"))
                            end
                            Configuration["Assistant Engines Status"] = "auto analysis complete · "..tostring(ScanData.SuggestedMove or "no suggestion")
                            if AssistantStatusLabel then AssistantStatusLabel.Text = "SHADOWMATE CORE · "..tostring(Configuration["ShadowMate Status"] or "tracking") end
                        end
                        if Configuration["Assistant Scan Generation"] == ScanGeneration then
                            Configuration["Assistant Scan Busy"] = false
                        end
                    end)
                end
            end
        end

        if not Session or Session.kind ~= "online" or Session.over then
            if Configuration["Auto Play"] and Configuration["Auto Play Status"] ~= "enabled · waiting for an online game" then
                Configuration["Auto Play Status"] = "enabled · waiting for an online game"
                UpdateToggle()
            end
            if Configuration["Last Session"] ~= nil
            or Configuration["Last FEN"] ~= nil
            or Configuration["Pending Move"] ~= nil
            or Configuration.Thinking then
                Configuration["Request Token"] = Configuration["Request Token"] + 1
                Configuration["Auto Play Token"] = Configuration["Auto Play Token"] + 1
                Configuration["Last Session"] = nil
                Configuration["Last FEN"] = nil
                Configuration["Pending Move"] = nil
                ResetOpponentModelState()
                Configuration.Thinking = false
                CancelScheduledAutoPlay()
            end
            Configuration.Clear_Arrow()
            ProfileLabel.Text = "Opponent: Unknown\nWaiting for an online game..."
        elseif not IsMyTurn(Session) then
            if Configuration["Auto Play"] and Configuration["Auto Play Status"] ~= "enabled · waiting for opponent" then
                Configuration["Auto Play Status"] = "enabled · waiting for opponent"
                UpdateToggle()
            end
            local SessionChanged = Configuration["Last Session"] ~= Session
            if SessionChanged then
                ResetOpponentModelState()
            end
            local PendingForBaseline = Configuration["Pending Move"]
            if PendingForBaseline then
                local ObservedFen = PolledFen or GetFen(Session)
                if ObservedFen then
                    if ObservedFen ~= PendingForBaseline.Fen
                    and PendingForBaseline.MultiPVLineRank
                    and PendingForBaseline.MultiPVSelectedMove then
                        SetMultiPVStatus(
                            "APPLIED CACHED LINE #" .. tostring(PendingForBaseline.MultiPVLineRank),
                            PendingForBaseline.MultiPVLineCount,
                            PendingForBaseline.MultiPVDepth,
                            tostring(PendingForBaseline.MultiPVSelectedMove) .. " · " .. tostring(PendingForBaseline.Source)
                        )
                    end
                    CommitOpponentBaseline(PendingForBaseline, ObservedFen)
                end
            end
            if SessionChanged then
                RollMatchSettings(true)
            end
            if SessionChanged
            or Configuration["Last FEN"] ~= nil
            or Configuration["Pending Move"] ~= nil
            or Configuration.Thinking then
                Configuration["Request Token"] = Configuration["Request Token"] + 1
                Configuration["Auto Play Token"] = Configuration["Auto Play Token"] + 1
                Configuration["Last Session"] = Session
                Configuration["Last FEN"] = nil
                Configuration["Pending Move"] = nil
                Configuration.Thinking = false
                CancelScheduledAutoPlay()
                Configuration.Clear_Arrow()
            end
        else
            local Fen = PolledFen or GetFen(Session)
            if Fen then
                if Configuration["Last Session"] ~= Session then
                    RollMatchSettings(true)
                    ResetOpponentModelState()
                    Configuration["Request Token"] = Configuration["Request Token"] + 1
                    Configuration["Auto Play Token"] = Configuration["Auto Play Token"] + 1
                    Configuration["Last Session"] = Session
                    Configuration["Prediction Cache Generation"] = (tonumber(Configuration["Prediction Cache Generation"]) or 0) + 1
                    Configuration["Predictive Reply Cache"] = nil
                    Configuration["Prediction Cache Status"] = "new game · awaiting a fresh PV"
                    Configuration["Showmanship State"] = nil
                    Configuration.InaccuracyBrain.SetShowmanshipStatus("new game · waiting for a safe midgame opportunity")
                    if PredictionStatusLabel then PredictionStatusLabel.Text = Configuration["Prediction Cache Status"] end
                    Configuration["Last FEN"] = nil
                    Configuration["Pending Move"] = nil
                    Configuration.Thinking = false
                    CancelScheduledAutoPlay()
                end

                if Configuration["Last FEN"] ~= nil
                and Configuration["Last FEN"] ~= Fen then
                    Configuration["Request Token"] = Configuration["Request Token"] + 1
                    Configuration["Auto Play Token"] = Configuration["Auto Play Token"] + 1
                    Configuration["Last FEN"] = nil
                    Configuration["Pending Move"] = nil
                    Configuration.Thinking = false
                    CancelScheduledAutoPlay()
                    Configuration.Clear_Arrow()
                end

                if os.clock() >= Configuration["Next Profile Scan"] then
                    Configuration["Next Profile Scan"] = os.clock() + 1
                    UpdateOpponentProfile(Session, Fen)
                end

                if Configuration["Last FEN"] == nil
                and not Configuration.Thinking
                and os.clock() >= Configuration["Next Request"] then
                    SecondaryEngine._RC6.RequestBestMove(Session, Fen)
                end

                local Pending = Configuration["Pending Move"]
                if Configuration["Auto Play"] and Pending then
                    Configuration.ScheduleAutoPlay(Pending)
                end
            end
        end
        end)
        if not IterationOk then
            Configuration["Main Loop Last Error"] = string.sub(tostring(IterationError), 1, 180)
            Configuration["Main Loop Error Count"] = (tonumber(Configuration["Main Loop Error Count"]) or 0) + 1
            if Configuration["Auto Play"] then
                Configuration["Request Token"] = Configuration["Request Token"] + 1
                Configuration.Thinking = false
                Configuration["Pending Move"] = nil
                Configuration["Last FEN"] = nil
                Configuration["Next Request"] = os.clock() + 0.75
                pcall(CancelScheduledAutoPlay)
            end
            local WarnAt = tonumber(Configuration["Main Loop Error Warn At"]) or 0
            if os.clock() >= WarnAt then
                Configuration["Main Loop Error Warn At"] = os.clock() + 5
                warn("[MOVE ASSIST RC6] Main session loop recovered from: " .. Configuration["Main Loop Last Error"])
            end
            task.wait(0.1)
        end
    end
end)

CleanupScript = function()
    if Closed then return end
    Closed = true
    Configuration["Auto Play"] = false
    Configuration["Auto Play Token"] = Configuration["Auto Play Token"] + 1
    CancelScheduledAutoPlay()
    Configuration["Request Token"] = Configuration["Request Token"] + 1
    Configuration.Thinking = false
    Configuration["Pending Move"] = nil
    Configuration["Predictive Reply Cache"] = nil
    Configuration["Play Scheduled"] = false

    pcall(function() Configuration.Clear_Arrow() end)
    for _, Connection in ipairs(Connections) do
        pcall(function() Connection:Disconnect() end)
    end
    table.clear(Connections)
    pcall(function()
        if Gui then Gui:Destroy() end
    end)
    pcall(function()
        if Configuration.OrionGui and Configuration.OrionGui.Parent then
            Configuration.OrionGui:Destroy()
        end
        Configuration.OrionGui = nil
    end)

    if ExecutorEnv and rawget(ExecutorEnv, CLEANUP_REGISTRY_KEY) == CleanupScript then
        ExecutorEnv[CLEANUP_REGISTRY_KEY] = nil
    end
    if SharedEnv and rawget(SharedEnv, CLEANUP_REGISTRY_KEY) == CleanupScript then
        SharedEnv[CLEANUP_REGISTRY_KEY] = nil
    end
    print("[MOVE ASSIST] Grandmaster Chess Suite unloaded")
end

if ExecutorEnv then ExecutorEnv[CLEANUP_REGISTRY_KEY] = CleanupScript end
if SharedEnv then SharedEnv[CLEANUP_REGISTRY_KEY] = CleanupScript end

if Configuration.OrionLib then
    Configuration.__RC6OrionInitOK, Configuration.__RC6OrionInitError = pcall(
        Configuration.OrionLib.Init,
        Configuration.OrionLib
    )
else
    Configuration.__RC6OrionInitOK = false
    Configuration.__RC6OrionInitError = "Orion library was not created"
end

if not Configuration.__RC6OrionInitOK then
    warn("[MOVE ASSIST RC6] Orion initialization failed: " .. tostring(Configuration.__RC6OrionInitError))
    pcall(CleanupScript)
    error("Move Assist RC6 stopped because Orion UI initialization failed: " .. tostring(Configuration.__RC6OrionInitError))
end
Configuration.__RC6OrionInitOK = nil
Configuration.__RC6OrionInitError = nil
