-- ╔══════════════════════════════════════════════════════╗
-- ║              BLOCKERMAN MINESWEEPER 
-- ╚══════════════════════════════════════════════════════╝

local RS  = game:GetService("ReplicatedStorage")

-- ─── CONFIG ────────────────────────────────────────────
local CFG = {
    TrustFlags          = true,
    MaxBruteForce       = 1000,
    MaxSolutions        = math.huge,
    MaxNodes            = 500_000_000,
    MonteCarloSamples   = 100_000,
    MaxSolveTime        = 2.0,
    MaxDPOps            = 10_000_000,
    MaxCascade          = 12,
    Debounce            = 0.02,
    MinesValueIsRemaining = false,
}

-- ─── ROBLOX REFS ────────────────────────────────────────
local FlagFolder = workspace:WaitForChild("Flag")
local Parts      = FlagFolder:WaitForChild("Parts")
local Info       = RS:WaitForChild("Info")
local GameRunning= Info:WaitForChild("GameRunning")
local MinesVal   = Info:FindFirstChild("Mines")
local FlagsRoot  = RS:WaitForChild("Flags")

-- ─── SETTINGS PARSE ─────────────────────────────────────
local function ReadSettings()
    local s = Info:FindFirstChild("Settings")
    local gx = s and (s:GetAttribute("GridSizeX") or s:GetAttribute("GridSize"))
    local gz = s and s:GetAttribute("GridSizeZ") or gx
    local ts = (s and s:GetAttribute("TileSize")) or 4
    if typeof(gx) == "Vector2" then gx, gz = gx.X, gx.Y
    elseif typeof(gx) == "Vector3" then gx, gz = gx.X, gx.Z end
    return gx, gz, ts, s
end

local GridW, GridH, TileStep, SettingsObj = ReadSettings()
local TotalTiles  = GridW and GridH and GridW * GridH or nil
local TotalMines  = MinesVal and MinesVal.Value or 0

-- ─── VISUALISATION LAYER ────────────────────────────────
local VizFolder = Instance.new("Folder")
VizFolder.Name   = "Solverstone"
VizFolder.Parent = workspace

local COLOR = {
    Safe    = Color3.fromRGB(0,   255, 0),
    Mine    = Color3.fromRGB(255, 0,   0),
    Best    = Color3.fromRGB(170, 0,   255),
    Unknown = Color3.fromRGB(255, 255, 0),
}

local function ProbColor(p)
    return p < 0.5
        and Color3.fromRGB(64, 224, 255):Lerp(Color3.fromRGB(255, 255, 0), p * 2)
        or  Color3.fromRGB(255, 255, 0):Lerp(Color3.fromRGB(255, 110, 0), (p - 0.5) * 2)
end

-- Integer RGB key for O(1) palette lookup
local function RGBKey(c)
    return math.round(c.R * 255) * 65536
         + math.round(c.G * 255) * 256
         + math.round(c.B * 255)
end

local function MakeKey(r, g, b) return r * 65536 + g * 256 + b end
local GREEN_KEYS  = { [MakeKey(117,205,100)] = true, [MakeKey(103,180,88)] = true }
local BEIGE_KEYS  = { [MakeKey(255,255,125)] = true, [MakeKey(230,230,113)] = true }

-- ─── PART POOL ──────────────────────────────────────────
local Pool    = {}
local Overlays= {}   -- tile → part
local DrawKey = {}   -- tile → state fingerprint

local function PoolAcquire(tile)
    local vp = table.remove(Pool) or (function()
        local p  = Instance.new("Part")
        p.Name        = "SolverViz"
        p.CastShadow  = false
        p.Material    = Enum.Material.Neon
        p.CanCollide  = false
        p.CanQuery    = false
        p.Anchored    = true
        local sg = Instance.new("SurfaceGui")
        sg.Name         = "SurfaceGui"
        sg.Face         = Enum.NormalId.Top
        sg.SizingMode   = Enum.SurfaceGuiSizingMode.PixelsPerStud
        sg.PixelsPerStud= 25
        sg.Parent       = p
        local lb = Instance.new("TextLabel")
        lb.Name                 = "Label"
        lb.BackgroundTransparency = 1
        lb.BorderSizePixel      = 0
        lb.Size                 = UDim2.new(1,0,1,0)
        lb.AnchorPoint          = Vector2.new(0.5, 0.5)
        lb.Position             = UDim2.new(0.5,0,0.5,0)
        lb.Font                 = Enum.Font.SourceSansBold
        lb.TextColor3           = Color3.new(0,0,0)
        lb.TextSize             = 70
        lb.TextStrokeTransparency = 0.6
        lb.Parent               = sg
        return p
    end)()
    vp.Size     = tile.Size * 0.8
    vp.Position = tile.Position + Vector3.new(0, 1.5, 0)
    vp.Parent   = VizFolder
    return vp
end

local function PoolRelease(vp)
    vp.Parent = nil
    table.insert(Pool, vp)
end

local function Draw(tile, col, text, hidden)
    local key = RGBKey(col) * 4 + (hidden and 2 or 0) + (text ~= "" and 1 or 0)
    if DrawKey[tile] == key then return end
    DrawKey[tile] = key
    local vp = Overlays[tile] or PoolAcquire(tile)
    Overlays[tile]          = vp
    vp.Color                = col
    vp.Transparency         = hidden and 1 or 0.3
    local lb = vp.SurfaceGui.Label
    lb.Text                 = text
    lb.TextTransparency     = hidden and 1 or 0
end

local function Undraw(tile)
    local vp = Overlays[tile]
    if not vp then return end
    PoolRelease(vp)
    Overlays[tile] = nil
    DrawKey[tile]  = nil
end

local function ClearAll()
    for tile in next, Overlays do Undraw(tile) end
end

-- ─── GRID INFRASTRUCTURE ────────────────────────────────
-- Compact grid key that avoids string alloc
local function GridKey(gx, gz) return (gx + 4096) * 8192 + (gz + 4096) end

local GridStep   = nil    -- inferred tile spacing when TileStep unknown
local Grid       = {}     -- GridKey → tile
local Adjacency  = {}     -- tile → {neighbor, ...}
local TileIndex  = {}     -- tile → integer id (1-based)
local TileCount  = 0
local BoundsDirty= true
local BoardBounds= nil
local LastSig    = nil

local OFFSETS = { {-1,-1},{0,-1},{1,-1},{-1,0},{1,0},{-1,1},{0,1},{1,1} }

local function TileGridPos(t)
    local step = TileStep or (GridStep and GridStep.X)
    if not step then return nil, nil end
    return math.round(t.Position.X / step),
           math.round(t.Position.Z / (TileStep or GridStep.Z))
end

local function IsEdge(gx, gz)
    return GridW and GridH
       and (gx <= 1 or gx >= GridW or gz <= 1 or gz >= GridH)
end

local function IsCorner(gx, gz)
    return GridW and GridH
       and (gx <= 1 or gx >= GridW) and (gz <= 1 or gz >= GridH)
end

local function RefreshBounds()
    BoundsDirty = false
    if GridW and GridH then
        BoardBounds = { MinX=1, MinZ=1, W=GridW, H=GridH }
        return
    end
    local minX, minZ, maxX, maxZ = math.huge, math.huge, -math.huge, -math.huge
    for t in next, Adjacency do
        local gx, gz = TileGridPos(t)
        if gx then
            if gx < minX then minX = gx end
            if gx > maxX then maxX = gx end
            if gz < minZ then minZ = gz end
            if gz > maxZ then maxZ = gz end
        end
    end
    BoardBounds = (minX < math.huge)
        and { MinX=minX, MinZ=minZ, W=maxX-minX+1, H=maxZ-minZ+1 }
        or  nil
end

-- ─── TILE METADATA ──────────────────────────────────────
local FlagModelNames = {}

local function RebuildFlagNames()
    local t = {}
    for _, sub in ipairs(FlagsRoot:GetChildren()) do
        if sub:IsA("Folder") then
            for _, m in ipairs(sub:GetChildren()) do t[m.Name] = true end
        end
    end
    FlagModelNames = t
end
RebuildFlagNames()

local function HasFlag(tile)
    for _, c in ipairs(tile:GetChildren()) do
        if c:IsA("Model") and FlagModelNames[c.Name] then return true end
    end
    return false
end

local function GetNumber(tile)
    local g = tile:FindFirstChild("NumberGui")
    local l = g and g:FindFirstChild("TextLabel")
    return (l and tonumber(l.Text)) or 0
end

-- ─── CONNECTION BOOKKEEPING ─────────────────────────────
local ConnColor = {}   -- tile → RBXScriptConnection
local ConnDesc  = {}   -- tile → RBXScriptConnection
local ConnText  = {}   -- descendant → RBXScriptConnection
local ConnFlag  = {}   -- tile → {conn, conn}
local ConnTop   = {}   -- top-level connections

-- ─── SOLVE QUEUE ────────────────────────────────────────
local Solving = false
local Pending = false

local function QueueSolve()
    if not GameRunning.Value then LastSig = nil; ClearAll(); return end
    if Solving then Pending = true; return end
    Solving = true
    task.delay(CFG.Debounce, function()
        Solving = false
        local ok, err = pcall(Solve) -- forward ref; defined below
        if not ok then warn("[UltraSolver] " .. tostring(err)) end
        if Pending then Pending = false; QueueSolve() end
    end)
end

-- ─── CONSTRAINT ENGINE ──────────────────────────────────
-- All solver logic is captured inside Solve() as upvalue-locals
-- to keep the hot path allocation-free.

function Solve()
    if not GameRunning.Value then ClearAll(); return end
    RebuildFlagNames()

    local hasMines  = MinesVal ~= nil
    local mineTotal = hasMines and MinesVal.Value or 0
    TotalMines = mineTotal

    -- Classify tiles + rolling hash (Zobrist-style)
    local greenTiles= {}
    local beigeSet  = {}
    local flagged   = {}
    local NEG_INF   = -math.huge
    local sig = (TileCount * 2246822519 + mineTotal * 3266489917) % 4294967291

    for t in next, Adjacency do
        local k = RGBKey(t.Color)
        if BEIGE_KEYS[k] then
            beigeSet[t] = true
            sig = (sig + (k + GetNumber(t) * 97 + 11) * 31 + 7) % 4294967291
        elseif GREEN_KEYS[k] then
            greenTiles[#greenTiles+1] = t
            local fl = HasFlag(t)
            flagged[t] = fl
            sig = (sig + (k + (fl and 6151 or 0)) * 31 + 7) % 4294967291
        else
            sig = (sig + k * 31 + 7) % 4294967291
        end
    end
    if sig == LastSig then return end
    if BoundsDirty then RefreshBounds() end

    -- ── State vector: 0=unknown, 1=safe, 2=mine ──────────
    local state = {}
    for _, t in ipairs(greenTiles) do state[t] = 0 end
    if CFG.TrustFlags then
        for _, t in ipairs(greenTiles) do
            if flagged[t] then state[t] = 2 end
        end
    end

    -- ── Constraint list/index ─────────────────────────────
    local cons    = {}
    local consOf  = {}   -- tile → {constraint, ...}
    local contra  = false

    local function BuildConstraints()
        cons, consOf, contra = {}, {}, false
        for b in next, beigeSet do
            local n = GetNumber(b)
            if n > 0 then
                local c = { Set={}, List={}, Rem=n }
                for _, nb in ipairs(Adjacency[b]) do
                    local s = state[nb]
                    if s == 0 then
                        c.Set[nb] = true
                        c.List[#c.List+1] = nb
                        local lst = consOf[nb]
                        if not lst then lst = {}; consOf[nb] = lst end
                        lst[#lst+1] = c
                    elseif s == 2 then
                        c.Rem -= 1
                    end
                end
                if #c.List > 0 then
                    cons[#cons+1] = c
                elseif c.Rem ~= 0 then
                    contra = true
                end
            end
        end
    end

    -- Unit propagation pass
    local function Propagate()
        local changed = false
        for _, c in ipairs(cons) do
            local target = (c.Rem == 0) and 1 or (c.Rem >= #c.List and 2 or 0)
            if target ~= 0 then
                for _, t in ipairs(c.List) do
                    if state[t] == 0 then state[t] = target; changed = true end
                end
            end
        end
        return changed
    end

    -- Subset-difference constraint derivation (eliminates subsumed constraints)
    local function SubsetClosure()
        local resolved = false
        for _ = 1, 32 do
            local n, seen, newOnes, added = #cons, {}, {}, false
            -- Hash existing constraints for dedup
            for i = 1, n do
                local ids = {}
                for _, t in ipairs(cons[i].List) do ids[#ids+1] = TileIndex[t] end
                table.sort(ids)
                local h = 0
                for _, id in ipairs(ids) do h = (h * 131 + id) % 4294967291 end
                seen[h] = true
            end
            for i = 1, n do
                local a = cons[i]
                -- Collect constraints that share variables with a and are larger
                local cand = {}
                for _, t in ipairs(a.List) do
                    for _, b in ipairs(consOf[t] or {}) do
                        if b ~= a and #b.List > #a.List then cand[b] = true end
                    end
                end
                for b in next, cand do
                    -- Check a ⊆ b
                    local sub = true
                    for _, t in ipairs(a.List) do
                        if not b.Set[t] then sub = false; break end
                    end
                    if sub then
                        local rem  = b.Rem - a.Rem
                        local diff = {}
                        for _, t in ipairs(b.List) do
                            if not a.Set[t] then diff[#diff+1] = t end
                        end
                        if #diff > 0 then
                            if rem == 0 or rem == #diff then
                                local s = (rem == 0) and 1 or 2
                                for _, t in ipairs(diff) do
                                    if state[t] == 0 then state[t] = s; resolved = true end
                                end
                            else
                                local ids = {}
                                for _, t in ipairs(diff) do ids[#ids+1] = TileIndex[t] end
                                table.sort(ids)
                                local h = 0
                                for _, id in ipairs(ids) do h = (h*131+id)%4294967291 end
                                if not seen[h] then
                                    seen[h] = true
                                    local nc = { Set={}, List=diff, Rem=rem }
                                    for _, t in ipairs(diff) do
                                        nc.Set[t] = true
                                        local lst = consOf[t]
                                        if not lst then lst={}; consOf[t]=lst end
                                        lst[#lst+1] = nc
                                    end
                                    newOnes[#newOnes+1] = nc
                                    added = true
                                end
                            end
                        end
                    end
                end
            end
            for _, nc in ipairs(newOnes) do cons[#cons+1] = nc end
            if resolved or not added then break end
        end
        return resolved
    end

    -- ── Gaussian elimination over integers (GF-style) ────────
    -- Finds forced assignments that pairwise subset-difference misses,
    -- specifically combinations of 3+ constraints that jointly force a cell.
    -- Works by reducing the augmented [A|b] system to row echelon form
    -- using exact integer arithmetic, then reading back unit rows.
    local function GaussianElim()
        if #cons == 0 then return false end

        -- Collect all unknown tiles referenced by any constraint
        local tileList, tilePos = {}, {}
        for _, c in ipairs(cons) do
            for _, t in ipairs(c.List) do
                if not tilePos[t] then
                    tileList[#tileList+1] = t
                    tilePos[t] = #tileList
                end
            end
        end
        local nv = #tileList
        local nc = #cons
        if nv == 0 then return false end

        -- Build augmented matrix rows as {coeff[], rhs}
        -- Each row: coefficients are 0 or 1, rhs is the constraint remainder
        local mat = {}
        for ri, c in ipairs(cons) do
            local row = table.create(nv + 1, 0)
            for _, t in ipairs(c.List) do
                row[tilePos[t]] = 1
            end
            row[nv + 1] = c.Rem
            mat[ri] = row
        end

        -- Forward elimination (partial pivoting by leading 1)
        local pivot = {}   -- col → pivot row index
        local pr = 1
        for col = 1, nv do
            -- Find a row at or below pr with a 1 in this column
            local found = nil
            for r = pr, nc do
                if mat[r][col] == 1 then found = r; break end
            end
            if found then
                mat[pr], mat[found] = mat[found], mat[pr]
                pivot[col] = pr
                -- Eliminate this column from all other rows
                for r = 1, nc do
                    if r ~= pr and mat[r][col] == 1 then
                        -- row[r] = row[r] XOR row[pr]  (subtract mod 2 = XOR for {0,1})
                        local rowR = mat[r]
                        local rowP = mat[pr]
                        for c2 = col, nv + 1 do
                            rowR[c2] = rowR[c2] - rowP[c2]
                            -- Clamp back to {0,1} by parity (handles over-subtract)
                            if rowR[c2] < 0 then rowR[c2] += 2 end
                        end
                    end
                end
                pr += 1
            end
        end

        -- Read back unit rows: a row with exactly one non-zero variable column
        -- forces that variable to the rhs value
        local resolved = false
        for r = 1, nc do
            local row = mat[r]
            local rhs = row[nv + 1]
            -- Check consistency: a row of all zeros with non-zero rhs is contradiction
            local nonzero, lastCol = 0, 0
            for col = 1, nv do
                if row[col] ~= 0 then nonzero += 1; lastCol = col end
            end
            if nonzero == 1 then
                local t = tileList[lastCol]
                -- rhs should be 0 (safe) or 1 (mine) for a unit row
                if rhs == 0 and state[t] == 0 then
                    state[t] = 1; resolved = true
                elseif rhs == 1 and state[t] == 0 then
                    state[t] = 2; resolved = true
                end
            end
        end
        return resolved
    end

    -- Full deduction loop
    local function Deduct()
        for _ = 1, 64 do
            BuildConstraints()
            if contra then return false end
            for _, c in ipairs(cons) do
                if c.Rem < 0 or c.Rem > #c.List then return false end
            end
            local ch = Propagate()
            if SubsetClosure() then ch = true end
            -- Gaussian pass after subset closure: catches what pairwise diff misses
            if GaussianElim() then ch = true end
            if not ch then break end
        end
        return true
    end

    -- ── Budget / remaining mines ──────────────────────────
    local function ComputeBudget()
        if not hasMines then return math.huge end
        local found = 0
        for _, t in ipairs(greenTiles) do
            if state[t] == 2 then
                if not (CFG.MinesValueIsRemaining and CFG.TrustFlags and flagged[t]) then
                    found += 1
                end
            end
        end
        return math.max(0, math.floor(
            CFG.MinesValueIsRemaining and mineTotal - found or mineTotal - found + 0.5
        ))
    end

    -- ─── BACKTRACKING SEARCH ENGINE ──────────────────────
    -- Builds a compact integer-indexed local problem for fast BT.
    local function MakeSearch(tiles)
        local n    = #tiles
        local tIdx = {}
        for i = 1, n do tIdx[tiles[i]] = i end

        -- Gather constraints touching these tiles
        local cSet, cList = {}, {}
        for i = 1, n do
            for _, c in ipairs(consOf[tiles[i]] or {}) do
                if not cSet[c] then cSet[c]=true; cList[#cList+1]=c end
            end
        end
        local nc   = #cList
        local vCon = table.create(n)   -- var → {ci, ...}
        local cVar = table.create(nc)  -- ci  → {vi, ...}
        local cRem = table.create(nc)
        for i = 1, n do vCon[i] = {} end
        for ci = 1, nc do
            local c = cList[ci]
            cRem[ci] = c.Rem
            local vars = {}
            for _, t in ipairs(c.List) do
                local vi = tIdx[t]
                if vi then
                    vars[#vars+1] = vi
                    local vc = vCon[vi]; vc[#vc+1] = ci
                end
            end
            cVar[ci] = vars
        end

        -- Runtime state (reused across calls via closure)
        local placed  = table.create(nc, 0)
        local left    = table.create(nc, 0)
        for ci = 1, nc do left[ci] = #cVar[ci] end
        local asgn    = table.create(n, -1)
        local trail   = {}
        local mines   = {}
        local count   = 0

        local propQ   = {}

        local function assign(v, val)
            asgn[v] = val; trail[#trail+1] = v; count += 1
            if val == 1 then mines[#mines+1] = v end
            for _, ci in ipairs(vCon[v]) do
                left[ci] -= 1
                if val == 1 then placed[ci] += 1 end
                propQ[#propQ+1] = ci
            end
        end

        local function prop()
            while #propQ > 0 do
                local ci = propQ[#propQ]; propQ[#propQ] = nil
                local need = cRem[ci] - placed[ci]
                local lft  = left[ci]
                if need < 0 or need > lft then
                    -- Clear queue
                    for i = 1, #propQ do propQ[i] = nil end
                    return false
                end
                if lft > 0 then
                    local forced = (need == 0) and 0 or (need == lft and 1 or -1)
                    if forced >= 0 then
                        for _, vi in ipairs(cVar[ci]) do
                            if asgn[vi] == -1 then assign(vi, forced) end
                        end
                    end
                end
            end
            return true
        end

        local function undo(mark)
            while #trail > mark do
                local v = trail[#trail]; trail[#trail] = nil
                local val = asgn[v]; asgn[v] = -1; count -= 1
                if val == 1 then mines[#mines] = nil end
                for _, ci in ipairs(vCon[v]) do
                    left[ci] += 1
                    if val == 1 then placed[ci] -= 1 end
                end
            end
        end

        return {
            N=n, NC=nc, VCon=vCon, CVar=cVar, CRem=cRem,
            Placed=placed, Left=left, Asgn=asgn,
            Trail=trail, Mines=mines,
            Count=function() return count end,
            Assign=assign, Prop=prop, Undo=undo,
        }
    end

    -- ── Exact enumeration (small partitions) ──────────────
    local nodesBudget = { n = 0 }
    local deadline    = os.clock() + CFG.MaxSolveTime
    local maxBudget   = math.huge  -- hoisted so bt() closure captures it before Enumerate is defined

    local function Enumerate(tiles)
        local s       = MakeSearch(tiles)
        local n, nc   = s.N, s.NC
        local cVar    = s.CVar;   local cRem  = s.CRem
        local placed  = s.Placed; local left  = s.Left
        local asgn    = s.Asgn;   local trail = s.Trail
        local mines   = s.Mines
        local assign  = s.Assign; local prop  = s.Prop; local undo = s.Undo
        local vCon    = s.VCon
        local cbm     = {}
        local freq    = table.create(n)
        local total   = 0
        local aborted = false
        local localN  = 0

        -- MRV + degree heuristic
        local function pickVar()
            local bestV, bestSlack, bestDeg = -1, math.huge, -1
            for ci = 1, nc do
                if left[ci] > 0 then
                    local slack = left[ci] - (cRem[ci] - placed[ci])
                    if slack < bestSlack then
                        bestSlack = slack; bestV = -1; bestDeg = -1
                        for _, v in ipairs(cVar[ci]) do
                            if asgn[v] == -1 then
                                local d = #vCon[v]
                                if d > bestDeg then bestDeg = d; bestV = v end
                            end
                        end
                    end
                end
            end
            return bestV
        end

        local function bt()
            if aborted then return end
            localN  += 1
            nodesBudget.n += 1
            if localN % 512 == 0 and
               (nodesBudget.n >= CFG.MaxNodes or os.clock() > deadline) then
                aborted = true; return
            end
            if s.Count() == n then
                total += 1
                local m = #mines
                cbm[m]  = (cbm[m] or 0) + 1
                for _, v in ipairs(mines) do
                    local f = freq[v]
                    if not f then f = {}; freq[v] = f end
                    f[m] = (f[m] or 0) + 1
                end
                if total >= CFG.MaxSolutions then aborted = true end
                return
            end
            local v = pickVar()
            if v < 0 then return end
            local mark = #trail
            assign(v, 0); if prop() then bt() end; undo(mark)
            if aborted then return end
            if #mines + 1 <= maxBudget then
                assign(v, 1); if prop() then bt() end; undo(mark)
            end
        end

        bt()
        return cbm, freq, total, aborted
    end

    -- ── Monte Carlo sampling (large partitions) ───────────
    local function SamplePart(tiles)
        local s       = MakeSearch(tiles)
        local n       = s.N
        local vCon    = s.VCon
        local cRem    = s.CRem
        local placed  = s.Placed; local left = s.Left
        local asgn    = s.Asgn;   local mines = s.Mines
        local assign  = s.Assign; local prop  = s.Prop; local undo = s.Undo

        local order = table.create(n)
        for i = 1, n do order[i] = i end

        -- Global density estimate
        local density
        if hasMines and TotalTiles then
            local unrevealed = math.max(1, TotalTiles - TileCount + #greenTiles)
            density = math.clamp(mineTotal / unrevealed, 0.02, 0.98)
        elseif hasMines then
            density = math.clamp(mineTotal / math.max(1, #greenTiles), 0.02, 0.98)
        else
            density = 0.21
        end

        local cbmS  = {}
        local freqS = table.create(n)
        local valid = 0

        for _ = 1, CFG.MonteCarloSamples do
            if _ % 32 == 0 and os.clock() > deadline then break end
            -- Fisher-Yates shuffle
            for i = n, 2, -1 do
                local j = math.random(i)
                order[i], order[j] = order[j], order[i]
            end
            local ok = true
            for pos = 1, n do
                local v = order[pos]
                if asgn[v] == -1 then
                    local canMine, canSafe, pn, pd = true, true, 0, 0
                    for _, ci in ipairs(vCon[v]) do
                        local need = cRem[ci] - placed[ci]
                        if need <= 0           then canMine = false end
                        if need > left[ci] - 1 then canSafe = false end
                        pn += need; pd += left[ci]
                    end
                    if canMine and canSafe then
                        local val = (math.random() < (pd > 0 and pn/pd or density)) and 1 or 0
                        assign(v, val)
                        if not prop() then ok = false; break end
                    elseif canMine then
                        assign(v, 1)
                        if not prop() then ok = false; break end
                    elseif canSafe then
                        assign(v, 0)
                        if not prop() then ok = false; break end
                    else
                        ok = false; break
                    end
                end
            end
            if ok and s.Count() == n then
                valid += 1
                local m = #mines
                cbmS[m] = (cbmS[m] or 0) + 1
                for _, v in ipairs(mines) do
                    local f = freqS[v]
                    if not f then f = {}; freqS[v] = f end
                    f[m] = (f[m] or 0) + 1
                end
            end
            undo(0)
        end
        return cbmS, freqS, valid
    end

    -- ─── GLOBAL DEDUCTION PASS ───────────────────────────
    local ok = Deduct()
    if not ok and CFG.TrustFlags then
        for _, t in ipairs(greenTiles) do state[t] = 0 end
        Deduct()
    end

    -- Global mine-budget trivial cases
    do
        local b = ComputeBudget()
        if b ~= math.huge then
            local unknowns = {}
            for _, t in ipairs(greenTiles) do
                if state[t] == 0 then unknowns[#unknowns+1] = t end
            end
            if #unknowns > 0 then
                if b == 0 then
                    for _, t in ipairs(unknowns) do state[t] = 1 end; Deduct()
                elseif b == #unknowns then
                    for _, t in ipairs(unknowns) do state[t] = 2 end; Deduct()
                end
            end
        end
    end
    if not GameRunning.Value then ClearAll(); return end

    -- ─── CASCADE PROBABILITY LOOP ────────────────────────
    local prob      = {}
    local freeProb  = 0.5
    local frontier  = {}
    local freeTiles = {}
    local failedParts = {}

    for cascade = 1, CFG.MaxCascade do
        if os.clock() > deadline then break end

        local budget  = ComputeBudget()
        local nUnknown= 0
        for _, t in ipairs(greenTiles) do
            if state[t] == 0 then nUnknown += 1 end
        end
        if budget ~= math.huge then
            budget = math.min(budget, nUnknown)
            maxBudget = budget
        end

        prob, frontier, freeTiles = {}, {}, {}
        for _, t in ipairs(greenTiles) do
            if state[t] == 0 then
                if consOf[t] then frontier[#frontier+1] = t
                else           freeTiles[#freeTiles+1] = t end
            end
        end

        -- BFS-connected components of the frontier
        local parts, visited = {}, {}
        for _, seed in ipairs(frontier) do
            if not visited[seed] then
                local component = {}
                local q, qh = {seed}, 1
                visited[seed] = true
                while qh <= #q do
                    local cur = q[qh]; qh += 1
                    component[#component+1] = cur
                    for _, c in ipairs(consOf[cur] or {}) do
                        for _, u in ipairs(c.List) do
                            if not visited[u] then
                                visited[u] = true; q[#q+1] = u
                            end
                        end
                    end
                end
                -- Canonical ordering: stable grid sort with TileIndex tiebreak
                table.sort(component, function(a, b)
                    local ax, az = TileGridPos(a)
                    local bx, bz = TileGridPos(b)
                    if ax and bx then
                        if ax ~= bx then return ax < bx end
                        if az ~= bz then return az < bz end
                    end
                    return (TileIndex[a] or 0) < (TileIndex[b] or 0)
                end)
                parts[#parts+1] = component
            end
        end

        -- Solve each component (exact or sampled)
        local partData = {}
        failedParts    = {}
        for _, tiles in ipairs(parts) do
            local done = false
            if #tiles <= CFG.MaxBruteForce then
                local cbm, freq, total, aborted = Enumerate(tiles)
                if not aborted and total > 0 then
                    partData[#partData+1] = { Tiles=tiles, Cbm=cbm, Freq=freq, Tot=total }
                    done = true
                end
            end
            if not done then
                local cbmS, freqS, valid = SamplePart(tiles)
                if valid > 0 then
                    partData[#partData+1] = { Tiles=tiles, Cbm=cbmS, Freq=freqS, Tot=valid }
                else
                    failedParts[#failedParts+1] = tiles
                end
            end
        end

        if not GameRunning.Value then ClearAll(); return end

        -- ── Segment min/max budget bounds ─────────────────────
        -- After solving each partition we know the minimum and maximum number
        -- of mines that can appear in it across all valid configurations.
        -- Summing these across all frontier partitions gives tight global
        -- bounds on how many mines must fall among the free (non-frontier)
        -- tiles — catching forced states the per-constraint passes miss.
        if hasMines and budget ~= math.huge and #partData > 0 then
            local frontierMin, frontierMax = 0, 0
            for _, pdt in ipairs(partData) do
                local lo, hi = math.huge, 0
                for k in next, pdt.Cbm do
                    if k < lo then lo = k end
                    if k > hi then hi = k end
                end
                if lo < math.huge then
                    frontierMin += lo
                    frontierMax += hi
                end
            end
            local freeMin = budget - frontierMax   -- mines that MUST be in free tiles
            local freeMax = budget - frontierMin   -- mines that CAN be in free tiles
            local nFree   = #freeTiles
            if nFree > 0 then
                if freeMax <= 0 then
                    -- No mines can be in free tiles → all free tiles are safe
                    for _, t in ipairs(freeTiles) do
                        if state[t] == 0 then state[t] = 1 end
                    end
                    Deduct()
                elseif freeMin >= nFree then
                    -- All free tiles must be mines
                    for _, t in ipairs(freeTiles) do
                        if state[t] == 0 then state[t] = 2 end
                    end
                    Deduct()
                end
            end
            -- Also constrain frontier partitions: if frontier must hold all
            -- remaining budget, any partition whose min == max is fully forced.
            for _, pdt in ipairs(partData) do
                local lo, hi = math.huge, 0
                for k in next, pdt.Cbm do
                    if k < lo then lo = k end
                    if k > hi then hi = k end
                end
                if lo == hi and lo < math.huge then
                    -- This partition has exactly one valid mine count.
                    -- Any tile whose mine-count frequency equals total solutions
                    -- at that count is forced.
                    local tot = pdt.Tot
                    for v, fk in next, pdt.Freq do
                        local cnt = fk[lo] or 0
                        local t   = pdt.Tiles[v]
                        if state[t] == 0 then
                            if cnt == tot then
                                state[t] = 2   -- mine in every solution
                            elseif cnt == 0 then
                                state[t] = 1   -- safe in every solution
                            end
                        end
                    end
                end
            end
        end

        -- ── Endgame full-board enumeration ────────────────────
        -- When the total number of unknown tiles is small enough, enumerate
        -- the entire board as one unit rather than per-partition.  This is
        -- strictly more accurate than combining independent partition results
        -- because it correctly accounts for the global mine-count constraint
        -- coupling every partition together.
        local allUnknown = {}
        for _, t in ipairs(greenTiles) do
            if state[t] == 0 then allUnknown[#allUnknown+1] = t end
        end
        local endgameThreshold = CFG.MaxBruteForce   -- reuse same BT limit
        if #allUnknown > 0 and #allUnknown <= endgameThreshold
           and #allUnknown <= 60 then   -- hard cap: 60 tiles ≈ 2^60 worst case
            local cbmG, freqG, totalG, abortedG = Enumerate(allUnknown)
            if not abortedG and totalG > 0 then
                -- Replace all per-partition probability data with global result
                partData = {{ Tiles = allUnknown, Cbm = cbmG, Freq = freqG, Tot = totalG }}
                freeTiles = {}   -- all tiles are now in the global partition
            end
        end

        -- ── Global mine-count DP for inter-part weighting ──
        local NEG = -math.huge
        local p = #partData
        local weighted = false
        freeProb = 0.5

        local function LogAdd(a, b)
            if a == NEG then return b end
            if b == NEG then return a end
            if a < b then a, b = b, a end
            return a + math.log(1 + math.exp(b - a))
        end

        local function LogComb(n, k)
            if k < 0 or k > n then return NEG end
            k = math.min(k, n - k)
            local s = 0
            for i = 1, k do s += math.log(n-k+i) - math.log(i) end
            return s
        end

        if hasMines and p > 0 then
            local pre = { [0] = { [0] = 0 } }
            for i = 1, p do
                local row = {}
                for m, w in next, pre[i-1] do
                    for k, c in next, partData[i].Cbm do
                        local nm = m + k
                        if nm <= budget then
                            row[nm] = LogAdd(row[nm] or NEG, w + math.log(c))
                        end
                    end
                end
                -- Prune beam to avoid exponential blowup
                local mx = NEG
                for _, w in next, row do if w > mx then mx = w end end
                if mx > NEG then
                    local cut = mx - 40
                    for m, w in next, row do if w < cut then row[m] = nil end end
                end
                pre[i] = row
            end

            local suf = { [p+1] = { [0] = 0 } }
            for i = p, 1, -1 do
                local row = {}
                for m, w in next, suf[i+1] do
                    for k, c in next, partData[i].Cbm do
                        local nm = m + k
                        if nm <= budget then
                            row[nm] = LogAdd(row[nm] or NEG, w + math.log(c))
                        end
                    end
                end
                local mx = NEG
                for _, w in next, row do if w > mx then mx = w end end
                if mx > NEG then
                    local cut = mx - 40
                    for m, w in next, row do if w < cut then row[m] = nil end end
                end
                suf[i] = row
            end

            local f   = #freeTiles
            local lcCache = {}
            local function LC(k)
                local v = lcCache[k]
                if v == nil then v = LogComb(f, k); lcCache[k] = v end
                return v
            end

            local wTotal = NEG
            for m, wgt in next, pre[p] do
                wTotal = LogAdd(wTotal, wgt + LC(budget - m))
            end

            if wTotal > NEG then
                local ops = 0
                for i = 1, p do
                    local a, b = 0, 0
                    for _ in next, pre[i-1] do a += 1 end
                    for _ in next, suf[i+1] do b += 1 end
                    ops += a * b
                end
                if ops <= CFG.MaxDPOps then
                    weighted = true
                    for i, pdt in ipairs(partData) do
                        -- Combine prefix[i-1] × suffix[i+1]
                        local others = {}
                        for m1, w1 in next, pre[i-1] do
                            for m2, w2 in next, suf[i+1] do
                                local x = m1 + m2
                                others[x] = LogAdd(others[x] or NEG, w1 + w2)
                            end
                        end
                        local wo = {}
                        for k in next, pdt.Cbm do
                            local acc = NEG
                            for x, wgt in next, others do
                                acc = LogAdd(acc, wgt + LC(budget - k - x))
                            end
                            wo[k] = acc
                        end
                        for v, fk in next, pdt.Freq do
                            local num = NEG
                            for k, c in next, fk do
                                num = LogAdd(num, math.log(c) + (wo[k] or NEG))
                            end
                            prob[pdt.Tiles[v]] = math.clamp(math.exp(num - wTotal), 0, 1)
                        end
                        for _, t in ipairs(pdt.Tiles) do
                            if prob[t] == nil then prob[t] = 0 end
                        end
                    end
                    if f > 0 then
                        local num = NEG
                        for m, wgt in next, pre[p] do
                            local fm = budget - m
                            if fm > 0 then
                                num = LogAdd(num, wgt + LC(fm) + math.log(fm))
                            end
                        end
                        freeProb = math.clamp(math.exp(num - wTotal) / f, 0, 1)
                    else
                        freeProb = 1
                    end
                end
            end
        end

        -- Fallback: per-part raw frequencies
        if not weighted then
            for _, pdt in ipairs(partData) do
                for v, fk in next, pdt.Freq do
                    local s = 0
                    for _, c in next, fk do s += c end
                    prob[pdt.Tiles[v]] = s / pdt.Tot
                end
                for _, t in ipairs(pdt.Tiles) do
                    if prob[t] == nil then prob[t] = 0 end
                end
            end
            if #freeTiles > 0 then
                if hasMines then
                    if TotalTiles then
                        local unrevealed   = TotalTiles - TileCount
                        local unknownMines = math.max(0, mineTotal - (#greenTiles - nUnknown))
                        freeProb = math.clamp(unknownMines / math.max(1, unrevealed), 0, 1)
                    else
                        freeProb = math.clamp(budget / math.max(1, nUnknown), 0, 1)
                    end
                else
                    freeProb = 0.25
                end
            end
        end

        -- Promote probabilistic certainties to deduced states
        local resolved = false
        for t, pv in next, prob do
            if pv <= 1e-7 then
                state[t] = 1; resolved = true
            elseif pv >= 1 - 1e-7 then
                state[t] = 2; resolved = true
            end
        end
        if not resolved or cascade == CFG.MaxCascade then break end
        Deduct()
    end

    -- ─── BEST MOVE SELECTION ─────────────────────────────
    BuildConstraints()
    frontier, freeTiles = {}, {}
    for _, t in ipairs(greenTiles) do
        if state[t] == 0 then
            if consOf[t] then frontier[#frontier+1] = t
            else           freeTiles[#freeTiles+1] = t end
        end
    end

    -- Information score: prefers tiles with more unknown constrained neighbours
    local function InfoScore(t)
        local gx, gz = TileGridPos(t)
        local s = 0
        for _, nb in ipairs(Adjacency[t]) do
            if state[nb] == 0 then
                s += 1
                if consOf[nb] then s += 2 end
            end
        end
        if gx and IsEdge(gx, gz) then
            s -= 1
            if IsCorner(gx, gz) then s -= 1 end
        end
        return s
    end

    local bestTile, bestProb, bestInfo = nil, math.huge, -1
    local TIE = 0.002

    local function Consider(t, pv)
        if not t then return end
        local inf = InfoScore(t)
        if pv < bestProb - TIE
        or (math.abs(pv - bestProb) <= TIE and inf > bestInfo) then
            bestProb = pv; bestTile = t; bestInfo = inf
        end
    end

    for t, pv in next, prob do
        if state[t] == 0 then Consider(t, pv) end
    end

    -- Failed partitions: pick centroid-nearest tile with density estimate
    local function Centroid(tiles)
        local cx, cy, cz, n = 0, 0, 0, #tiles
        for _, t in ipairs(tiles) do
            local p = t.Position; cx += p.X; cy += p.Y; cz += p.Z
        end
        return Vector3.new(cx/n, cy/n, cz/n)
    end
    local function Nearest(tiles, c)
        local best, bd = tiles[1], math.huge
        for _, t in ipairs(tiles) do
            local d = (t.Position - c).Magnitude
            if d < bd then bd = d; best = t end
        end
        return best
    end

    for _, tiles in ipairs(failedParts) do
        local est = hasMines
            and math.clamp(mineTotal / math.max(1, #greenTiles), 0, 1)
            or  0.5
        Consider(Nearest(tiles, Centroid(tiles)), est)
    end

    -- Best free tile
    if #freeTiles > 0 then
        local bf, bfp, bi = nil, math.huge, -1
        for _, t in ipairs(freeTiles) do
            local inf = InfoScore(t)
            if freeProb < bfp - 1e-9
            or (math.abs(freeProb - bfp) <= 1e-9 and inf > bi) then
                bfp = freeProb; bf = t; bi = inf
            end
        end
        if bf then Consider(bf, bfp) end
    end

    if not GameRunning.Value then ClearAll(); return end

    -- ─── RENDER OVERLAYS ─────────────────────────────────
    local drawn = {}
    for _, t in ipairs(greenTiles) do
        local s = state[t]
        local onBoundary = false
        for _, nb in ipairs(Adjacency[t]) do
            if beigeSet[nb] then onBoundary = true; break end
        end

        if s == 2 and onBoundary then
            Draw(t, COLOR.Mine,    "X",  HasFlag(t)); drawn[t] = true
        elseif s == 1 and onBoundary then
            Draw(t, COLOR.Safe,    "",   false);      drawn[t] = true
        elseif s == 0 and onBoundary then
            local pv = prob[t]
            local col = (t == bestTile) and COLOR.Best
                     or (pv and ProbColor(pv) or COLOR.Unknown)
            Draw(t, col, "?", false); drawn[t] = true
        elseif s == 0 and t == bestTile then
            Draw(t, COLOR.Best, "?", false); drawn[t] = true
        end
    end
    for t in next, Overlays do
        if not drawn[t] then Undraw(t) end
    end
    LastSig = sig
end

-- ─── TILE REGISTRATION ──────────────────────────────────
local function HookDescendant(d)
    if d:IsA("TextLabel") and not ConnText[d] then
        ConnText[d] = d:GetPropertyChangedSignal("Text"):Connect(QueueSolve)
    end
end

local function OnFlagEvent(child)
    if child:IsA("Model") then
        if not FlagModelNames[child.Name] then RebuildFlagNames() end
        if FlagModelNames[child.Name] then QueueSolve() end
    end
end

local function RegisterTile(tile, skipQueue)
    if not tile:IsA("BasePart") or Adjacency[tile] then return end
    Adjacency[tile] = {}
    TileCount += 1
    TileIndex[tile] = TileCount

    local gx, gz
    if TileStep then
        gx = math.round(tile.Position.X / TileStep)
        gz = math.round(tile.Position.Z / TileStep)
    else
        if not GridStep then GridStep = { X = tile.Size.X, Z = tile.Size.Z } end
        gx = math.round(tile.Position.X / GridStep.X)
        gz = math.round(tile.Position.Z / GridStep.Z)
    end

    for _, off in ipairs(OFFSETS) do
        local neighbor = Grid[GridKey(gx + off[1], gz + off[2])]
        if neighbor then
            local an = Adjacency[neighbor]
            Adjacency[tile][#Adjacency[tile]+1] = neighbor
            an[#an+1] = tile
        end
    end
    Grid[GridKey(gx, gz)] = tile
    BoundsDirty = true

    ConnColor[tile] = tile:GetPropertyChangedSignal("Color"):Connect(QueueSolve)
    for _, d in ipairs(tile:GetDescendants()) do HookDescendant(d) end
    ConnDesc[tile] = tile.DescendantAdded:Connect(HookDescendant)
    ConnFlag[tile] = {
        tile.ChildAdded:Connect(OnFlagEvent),
        tile.ChildRemoved:Connect(OnFlagEvent),
    }
    if not skipQueue then QueueSolve() end
end

local function SwapRemove(tbl, target)
    for i, v in ipairs(tbl) do
        if v == target then
            tbl[i] = tbl[#tbl]
            tbl[#tbl] = nil
            return
        end
    end
end

local function UnregisterTile(tile)
    Undraw(tile)
    if ConnColor[tile] then ConnColor[tile]:Disconnect(); ConnColor[tile] = nil end
    if ConnDesc[tile]  then ConnDesc[tile]:Disconnect();  ConnDesc[tile]  = nil end
    if ConnFlag[tile]  then
        for _, c in ipairs(ConnFlag[tile]) do c:Disconnect() end
        ConnFlag[tile] = nil
    end
    for _, d in ipairs(tile:GetDescendants()) do
        if ConnText[d] then ConnText[d]:Disconnect(); ConnText[d] = nil end
    end

    local step = TileStep or (GridStep and GridStep.X)
    if step then
        local gx = math.round(tile.Position.X / step)
        local gz = math.round(tile.Position.Z / (TileStep or GridStep.Z))
        local k  = GridKey(gx, gz)
        if Grid[k] == tile then Grid[k] = nil end
    end

    if Adjacency[tile] then
        for _, nb in ipairs(Adjacency[tile]) do
            if Adjacency[nb] then SwapRemove(Adjacency[nb], tile) end
        end
        Adjacency[tile] = nil
    end
    TileIndex[tile] = nil
    TileCount -= 1
    BoundsDirty = true
end

-- ─── SETUP / TEARDOWN ────────────────────────────────────
local function DisconnectAll()
    for _, c in next, ConnColor do c:Disconnect() end
    for _, c in next, ConnDesc  do c:Disconnect() end
    for _, c in next, ConnText  do c:Disconnect() end
    for _, cs in next, ConnFlag do for _, c in ipairs(cs) do c:Disconnect() end end
    ConnColor, ConnDesc, ConnText, ConnFlag = {}, {}, {}, {}
end

local function Setup()
    DisconnectAll()
    Adjacency, TileIndex, Grid = {}, {}, {}
    TileCount, LastSig, BoardBounds, BoundsDirty = 0, nil, nil, true

    GridW, GridH, TileStep, SettingsObj = ReadSettings()
    TotalTiles = GridW and GridH and GridW * GridH or nil
    if MinesVal then TotalMines = MinesVal.Value end

    ClearAll()
    for _, t in ipairs(Parts:GetChildren()) do RegisterTile(t, true) end
    QueueSolve()
end

local function Cleanup()
    ClearAll()
    DisconnectAll()
    for _, c in ipairs(ConnTop) do c:Disconnect() end
    ConnTop = {}
    for _, p in ipairs(Pool) do p:Destroy() end
    Pool = {}
    Adjacency, TileIndex, Grid = {}, {}, {}
    BoardBounds, LastSig = nil, nil
    if VizFolder.Parent then VizFolder:Destroy() end
    _G.CleanupUltraSolver = nil
    _G.UltraSolverInfo    = nil
end

-- ─── GLOBAL API ──────────────────────────────────────────
_G.CleanupUltraSolver = Cleanup
_G.UltraSolverInfo = function()
    return {
        GridSize          = GridW and GridH and { X=GridW, Z=GridH } or nil,
        TileSize          = TileStep,
        TotalExpectedTiles= TotalTiles,
        Density           = TotalTiles and (TotalMines / TotalTiles) or nil,
        TileCount         = TileCount,
    }
end

-- ─── LIFECYCLE CONNECTIONS ───────────────────────────────
ConnTop[#ConnTop+1] = Parts.ChildAdded:Connect(function(c) RegisterTile(c, false) end)
ConnTop[#ConnTop+1] = Parts.ChildRemoved:Connect(UnregisterTile)
ConnTop[#ConnTop+1] = GameRunning:GetPropertyChangedSignal("Value"):Connect(function()
    if GameRunning.Value then Setup()
    else LastSig = nil; ClearAll() end
end)
if MinesVal then
    ConnTop[#ConnTop+1] = MinesVal:GetPropertyChangedSignal("Value"):Connect(QueueSolve)
end
if SettingsObj then
    ConnTop[#ConnTop+1] = SettingsObj.AttributeChanged:Connect(function(attr)
        if (attr == "GridSize" or attr == "GridSizeX" or
            attr == "GridSizeZ" or attr == "TileSize") and GameRunning.Value then
            Setup()
        end
    end)
end

if GameRunning.Value then Setup() end