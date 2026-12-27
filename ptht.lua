-- PTHT CGT (CGT V1.53 Lua API)
-- Alur: Harvest -> Plant -> UWS -> tunggu -> Harvest ... sampai TotalPTHT tercapai.
-- Ubah default di tabel Cfg atau lewat window UI. Tekan "Start PTHT" setelah masuk world farm.

local Cfg = {
  SeedID        = 16879,
  MagBG         = 3734,   -- background magplant (0 = semua magplant)
  StartCount    = 0,
  TotalPTHT     = 1,      -- 0 = tanpa batas
  PlantY        = 0,      -- 0 = otomatis dari posisi avatar saat start
  MirrorPlant   = false,
  VerticalPlant = true,
  UseMRAY       = true,
  UseUWS        = true,   -- false = akun ke-2 (hanya menanam ulang terus)
  MissTree      = 1000,   -- toleransi tile kosong = MissTree / 10
  MissLimit     = 3,      -- gagal tanam berturut-turut -> pindah magplant
  RespawnOnMagSwitch = true, -- respawn dulu sebelum ambil remote magplant lain
  DelayEntering = 5000,
  DelayHarvest  = 200,
  DelayPlant    = 80,
  DelayUWS      = 5000,
  MaxTPS        = 10,     -- batas gerak tile/detik (0 = tanpa batas)
  StepDelay     = 130,
  EmptyStopSec  = 60,     -- stop jika semua magplant kosong selama ini
  AutoGhost     = false,  -- true = jaga ghost ON lewat /ghost
  HideDialogs   = true,
  -- gerak aman & speedhack
  FindPathMove    = true, -- jalan antar tile pakai FindPath perlahan, BUKAN teleport
  StepTiles       = 2,    -- langkah maksimum per hop kecil (tile); dipakai untuk jarak dekat / cadangan
  MoveTimeoutSec  = 10,   -- batas waktu FindPath per perpindahan, lalu pakai hop kecil
  StrictPlant     = true, -- tanam berurutan tile demi tile, verifikasi tiap tile, jalan 1 langkah (tidak loncat/skip)
  FillGaps        = true, -- sebelum UWS, sapu ulang & isi tile kosong yang terlewat
  GapSweeps       = 3,    -- maksimal sapuan pengisian tile kosong
  PlantRetry      = 2,    -- ulangi tanam di tile yang sama jika belum terisi seed
  VerifyMs        = 700,  -- tunggu konfirmasi server per percobaan (ms)
  SoftMove        = true, -- jalan perlahan (FindPath) setelah respawn/reconnect/speedhack, bukan langsung loncat
  SpeedPauseSec   = 5,    -- diam sebentar saat terkena speedhack (detik)
  SoftTimeoutSec  = 40,   -- batas waktu jalan perlahan sebelum lanjut (detik)
  DebugMsg        = false,-- cetak pesan console berbau cheat/speed/hack (untuk cek teks speedhack server)
  -- respawn & checkpoint
  AutoRespawn       = true,
  PointX            = 1,
  PointY            = 0,  -- 0 dan PointX 0 = tidak kembali ke checkpoint
  DelayRespawn      = 4000,
  DelayAfterRespawn = 2000,
  -- consumable & cheat
  ConsumeLucky  = true,   -- Clover (528) + Songpyeon (1056) tiap 30 menit
  AutoBuyCheats = true,
  TakeUWS       = false,  -- ambil UWS otomatis saat habis
  UseVending    = false,  -- false = ambil dari drop di world
  VendingX      = 0,
  VendingY      = 0,
  DelayTake     = 1000,
  -- webhook discord
  WebhookPTHT   = false,
  WebhookUrl    = "",
  WebhookBrand  = "Gapyz Sanctuary", -- judul embed: "<brand> PTHT | PTHT LOG"
  DiscordID     = "0",
}

local Defaults = {}
for k, v in pairs(Cfg) do Defaults[k] = v end

-- ============================================================
-- State
-- ============================================================
local Running, StartRequested, TestHook = false, false, false
local Phase = "harvest"            -- "harvest" | "plant"
local Mag, Now = {}, 1
local Order = {}
local PlantX, PlantFar, StartY = 0, 10, 0
local WorldName, Nick = "", "Unknown"
local PTHT, SprayUWS = 0, 0
local RemoteEmpty, MagEmpty = true, false
local EmptyStreak, HarvestedAny = 0, false
local ExpectUntil, LastMoveAt = 0, 0
local StartTime, StartGems, PTHTStart = 0, 0, 0
local PTHTGems = nil                        -- gems di awal putaran PTHT (untuk profit per PTHT)
local Missed, PassPlaced = 0, 0
local GhostActive, GhostHold = false, false
local LastConsume, CheatAt, LastCheatSend = 0, nil, -100000
local GemLock = false                       -- true setelah server konfirmasi "No-Gem-Drop"
local SpeedHit, SpeedBusy = false, false   -- terkena speedhack / sedang ditangani
local DlgQueue, OwnDialogUntil = {}, 0        -- antrean event dialog menu & penanda dialog milik script
local StrictMove = false                    -- true saat menanam: jalan 1 tile per langkah
local SoftNext = false                      -- gerakan berikutnya dilakukan perlahan
local LastTile = nil                        -- tile terakhir yang dikerjakan
local NextTakeCheck, TakeCooldown = 0, 0
local MagSwitch, MagDialog, MagWalkFail = false, nil, 0
local ConsumableID = {12600}

-- ============================================================
-- Helper
-- ============================================================
local function toint(v) return math.floor(tonumber(v) or 0) end
local function truthy(v) return v == true or v == 1 or v == "1" or v == "true" end
local function sign(v) return (v > 0 and 1) or (v < 0 and -1) or 0 end
local function now() return Script.GetTime() end
local LogRing = {}                        -- 6 baris terakhir untuk panel Log di GUI
local function Say(msg)
  LogToConsole("`b[PTHT]`` " .. tostring(msg))
  local okd, stamp = pcall(os.date, "%H:%M:%S")
  local clean = tostring(msg):gsub("`.", "")
  LogRing[#LogRing + 1] = (okd and stamp or "--:--:--") .. "  " .. clean:sub(1, 52)
  if #LogRing > 6 then table.remove(LogRing, 1) end
end
local function Overlay(text) pcall(SendVariantList, {[0] = "OnTextOverlay", [1] = text}) end
local function IsKilled(e) return tostring(e):find("Killed", 1, true) ~= nil end

local function WorldInfo()
  local ok, w = pcall(GetWorld)
  if ok and type(w) == "table" and w.name and w.name ~= "" then return w end
  return nil
end
local function InWorld() return WorldInfo() ~= nil end

local function MyPos()
  local ok, me = pcall(GetLocal)
  if not ok or type(me) ~= "table" or not me.pos then return nil end
  return math.floor(me.pos.x / 32), math.floor(me.pos.y / 32)
end

local function SafeTile(x, y)
  local ok, t = pcall(GetTile, x, y)
  if ok then return t end
  return nil
end

local function Raw(p)
  local c = {}
  for k, v in pairs(p) do c[k] = v end
  if c.flags == nil and c.state ~= nil then c.flags = c.state end
  SendPacketRaw(false, c)
end

local function inv(id)
  local ok, list = pcall(GetInventory)
  if not ok or type(list) ~= "table" then return 0 end
  for _, it in ipairs(list) do
    if it.id == id then return it.amount end
  end
  return 0
end

local function GetGems()
  local ok, info = pcall(GetPlayerInfo)
  if ok and type(info) == "table" then return info.gems or 0 end
  return 0
end

local function Nmek(num)
  local f, k = tostring(math.floor(tonumber(num) or 0)), nil
  while true do
    f, k = f:gsub("^(-?%d+)(%d%d%d)", "%1,%2")
    if k == 0 then break end
  end
  return f
end

local function FTime(sec)
  sec = sec or 0
  local d, h = math.floor(sec / 86400), math.floor(sec % 86400 / 3600)
  local m, s = math.floor(sec % 3600 / 60), math.floor(sec % 60)
  if d > 0 then return string.format("%dd %dh %dm %ds", d, h, m, s) end
  if h > 0 then return string.format("%dh %dm %ds", h, m, s) end
  if m > 0 then return string.format("%dm %ds", m, s) end
  return string.format("%ds", s)
end

local function jesc(s)
  s = tostring(s):gsub("\\", "\\\\"):gsub('"', '\\"')
  return (s:gsub("\n", "\\n"):gsub("\r", "\\r"):gsub("\t", "\\t"))
end

-- MakeRequest tidak boleh dipanggil dari hook; hanya dari thread utama.
local function SendWebhook(body)
  if not Cfg.WebhookPTHT or Cfg.WebhookUrl == "" or type(MakeRequest) ~= "function" then return end
  pcall(MakeRequest, Cfg.WebhookUrl, "POST", {["Content-Type"] = "application/json"}, body, 4000)
end

local function Mention() return "<@" .. tostring(Cfg.DiscordID) .. ">" end
local function WebhookText(text)
  SendWebhook('{"content":"' .. Mention() .. ' ' .. jesc(text) .. '"}')
end
local function ExpectDialog(ms) ExpectUntil = now() + (ms or 3000) end

-- /ghost adalah toggle: status dilacak sendiri agar tidak ter-toggle dua kali
local function SetGhost(on)
  on = on and true or false
  if GhostActive == on or not InWorld() then return end
  SendPacket(2, "action|input\n|text|/ghost")
  GhostActive = on
  Say(on and "`2Ghost ON" or "`4Ghost OFF")
  Sleep(300)
end

local function SyncGhost()
  if Cfg.AutoGhost and not GhostActive and not GhostHold then SetGhost(true) end
end

local function SendCheatState(force)
  local t = now()
  if not force and t - LastCheatSend < 1500 then return end
  LastCheatSend = t
  ExpectDialog(3000)
  SendPacket(2, "action|dialog_return\ndialog_name|cheats\ncheck_gems|1\n")
end

local function BuyCheats()
  ExpectDialog(3000)
  SendPacket(2, "action|dialog_return\ndialog_name|buycheat\ndialog_name|cheats\nbuttonClicked|1\n")
end

-- Kirim Don't Drop Gems lalu tunggu konfirmasi server ("No-Gem-Drop mod added"). Ulangi bila belum ada.
local function EnsureNoGemDrop(reason, tries)
  GemLock = false
  for attempt = 1, tries or 2 do
    SendCheatState(true)
    local waited = 0
    while waited < 4000 and not GemLock and Running and InWorld() do
      Sleep(200)
      waited = waited + 200
    end
    if GemLock then
      Say("`2Don't Drop Gems aktif (" .. reason .. ")")
      return true
    end
    if not Running or not InWorld() then return false end
    Say("`9Konfirmasi No-Gem-Drop belum ada (" .. attempt .. "/" .. (tries or 2) .. ")")
  end
  Say("`4No-Gem-Drop belum terkonfirmasi (mungkin sudah aktif sebelumnya). Cek Cheat Menu bila gems masih drop")
  return false
end

-- ============================================================
-- Gerak
-- ============================================================
local function Pace(dist)
  if (Cfg.MaxTPS or 0) <= 0 or dist <= 0 then return end
  local wait = math.floor(dist * 1000 / Cfg.MaxTPS) - (now() - LastMoveAt)
  if wait > 0 then Sleep(wait) end
  LastMoveAt = now()
end

local function Warp(x, y, full)
  Raw({px = x, py = y, x = x * 32, y = y * 32})
  pcall(SetLocalPos, x * 32, y * 32)
  local ok, me = pcall(GetLocal)
  if ok and type(me) == "table" and me.netid and me.netid ~= -1 then
    pcall(SendVariantList, {[0] = "OnSetPos", [1] = {x = x * 32, y = y * 32}}, me.netid)
  end
  if full then Raw({type = 3, state = 1, value = 0, px = x, py = y, x = x * 32, y = y * 32}) end
end

local function WaitAt(x, y)
  for _ = 1, 5 do
    if not InWorld() then return false end
    Sleep(Cfg.StepDelay)
    local px, py = MyPos()
    if px == x and py == y then return true end
  end
  return false
end

-- Jalan ke tile memakai FindPath bawaan (berjalan/melompat sungguhan, tanpa teleport).
local function SoftMove(tx, ty, why, timeoutSec)
  if not InWorld() then return false end
  local cx, cy = MyPos()
  if cx and math.abs(cx - tx) + math.abs(cy - ty) <= 1 then return true end
  if why then Say("`9Jalan perlahan ke " .. tx .. "," .. ty .. " (" .. why .. ")") end
  local limit = (timeoutSec or Cfg.SoftTimeoutSec) * 1000
  local t0, lastSend = now(), -100000
  while Running and InWorld() and not SpeedHit do
    local px, py = MyPos()
    if px and math.abs(px - tx) + math.abs(py - ty) <= 1 then
      LastMoveAt = now()
      return true
    end
    if now() - t0 > limit then
      if why then Say("`9Jalan perlahan timeout, lanjut") end
      return false
    end
    if now() - lastSend >= 3000 then
      lastSend = now()
      pcall(FindPath, tx, ty)
    end
    Sleep(100)
  end
  return false
end

local function StepSize() return StrictMove and 1 or Cfg.StepTiles end

-- Hop kecil bertahap (maks StepTiles per langkah, dibatasi MaxTPS). Cadangan bila FindPath gagal.
local function StepMove(tx, ty)
  local cx, cy = MyPos()
  if not cx then return end
  local steps, noprog = 0, 0
  while (cx ~= tx or cy ~= ty) and Running and InWorld() and not SpeedHit and steps < 1000 do
    steps = steps + 1
    local dx, dy = tx - cx, ty - cy
    local nx, ny = cx, cy
    if math.abs(dx) >= math.abs(dy) then
      nx = cx + sign(dx) * math.min(StepSize(), math.abs(dx))
    else
      ny = cy + sign(dy) * math.min(StepSize(), math.abs(dy))
    end
    Pace(math.abs(nx - cx) + math.abs(ny - cy))
    Warp(nx, ny, true)
    if WaitAt(nx, ny) then
      cx, cy, noprog = nx, ny, 0
    else
      noprog = noprog + 1
      if noprog >= 3 then
        pcall(FindPath, tx, ty)
        return
      end
    end
    Sleep(10)
  end
end

local function TelePath(tx, ty)
  if not InWorld() then return end
  local cx, cy = MyPos()
  if not cx then pcall(FindPath, tx, ty) return end
  local dist = math.abs(cx - tx) + math.abs(cy - ty)
  if dist == 0 then return end
  if Cfg.FindPathMove and dist > StepSize() then
    if SoftMove(tx, ty, nil, Cfg.MoveTimeoutSec) then return end
    if not Running or SpeedHit or not InWorld() then return end
  end
  StepMove(tx, ty)
end

local function MoveAboveAndWait(tx, ty, timeout)
  if (tx == nil or tx <= 0) and (ty == nil or ty <= 0) then return true end
  local targetY = math.max(0, ty - 1)
  pcall(TelePath, tx, targetY)
  local waited = 0
  while waited < timeout and InWorld() and Running do
    Sleep(200)
    waited = waited + 200
    local lx, ly = MyPos()
    if lx == tx and (ly == targetY or ly == ty) then return true end
  end
  return false
end

-- Terkena speedhack: berhenti total sebentar, lalu perlahan FindPath ke tile terakhir.
local function HandleSpeedHit()
  SpeedBusy = true
  local target = LastTile
  if not target then
    local x, y = MyPos()
    if x then target = {x = x, y = y} end
  end
  Say("`4Terkena speedhack! Diam " .. Cfg.SpeedPauseSec .. " detik...")
  WebhookText(Nick .. " terkena speedhack, jeda " .. Cfg.SpeedPauseSec .. " detik")
  local waited = 0
  while waited < Cfg.SpeedPauseSec * 1000 and Running and InWorld() do
    Sleep(250)
    waited = waited + 250
  end
  if target and Running and InWorld() and not RemoteEmpty then
    SoftMove(target.x, target.y, "setelah speedhack")
    LastMoveAt = now()
  end
  SoftNext, SpeedHit, SpeedBusy = false, false, false
end

-- ============================================================
-- Respawn & checkpoint
-- Ghost dimatikan sebelum respawn dan ditahan mati selama perjalanan ke checkpoint.
-- keepOff = true : ghost tetap ditahan mati sampai pemanggil melepas GhostHold.
-- keepOff = false: ghost dinyalakan lagi setelah sampai di checkpoint.
-- ============================================================
local function DoRespawn(reason, keepOff)
  Sleep(500)
  Say("`2AutoRespawn " .. reason .. "...")
  GhostHold = true
  if GhostActive then SetGhost(false) end
  SendPacket(2, "action|respawn\n")
  GhostActive = false
  Sleep(Cfg.DelayRespawn)
  if Cfg.PointX > 0 or Cfg.PointY > 0 then
    MoveAboveAndWait(Cfg.PointX, Cfg.PointY, 5000)
    Sleep(Cfg.DelayAfterRespawn)
  end
  SoftNext = true                            -- jangan langsung mengejar tile pertama
  if not keepOff then
    GhostHold = false
    SyncGhost()
  end
end

-- ============================================================
-- Consumable: consume & ambil UWS
-- ============================================================
local function DoConsume()
  local cx, cy = MyPos()
  if not InWorld() or not cx then return end
  for _, item in ipairs({528, 1056}) do
    if inv(item) > 0 then
      Raw({type = 3, value = item, px = cx, py = cy, x = cx * 32, y = cy * 32})
      Sleep(500)
    end
  end
  LastConsume = os.time()
  Say("`1Auto Consume! X: `2" .. cx .. "`1 Y: `2" .. cy)
end

local function CheckConsume()
  if Cfg.ConsumeLucky and os.time() - LastConsume >= 1800 then DoConsume() end
end

local function WaitInv(id, ms)
  local waited = 0
  while waited < ms and Running do
    if inv(id) >= 1 then return true end
    Sleep(200)
    waited = waited + 200
  end
  return inv(id) >= 1
end

-- berdiri di sebelah vending (atas, kiri, kanan, bawah); vending itu block padat
local function ReachBeside(vx, vy)
  for _, p in ipairs({{vx, vy - 1}, {vx - 1, vy}, {vx + 1, vy}, {vx, vy + 1}}) do
    if p[1] >= 0 and p[2] >= 0 and Running then
      TelePath(p[1], p[2])
      Sleep(150)
      local mx, my = MyPos()
      if mx == p[1] and my == p[2] then return true end
    end
  end
  return false
end

local function WrenchTile(tx, ty)
  local mx, my = MyPos()
  if not mx then return end
  ExpectDialog(4000)
  Raw({type = 3, value = 32, px = tx, py = ty, x = mx * 32, y = my * 32})
  Sleep(600)
end

local function TakeFromVending(cid)
  local vx, vy = Cfg.VendingX, Cfg.VendingY
  if vx <= 0 and vy <= 0 then
    Say("`4Posisi vending belum diatur (Save Vending position)")
    return false
  end
  GhostHold = true
  if GhostActive then SetGhost(false) end    -- saat ghost tidak bisa wrench / ambil item
  if not ReachBeside(vx, vy) then
    Say("`4Tidak bisa mencapai vending " .. vx .. "," .. vy)
    GhostHold = false
    return false
  end
  Sleep(Cfg.DelayTake)
  WrenchTile(vx, vy)                         -- pemilik: tarik stock
  ExpectDialog(3000)
  SendPacket(2, "action|dialog_return\ndialog_name|vend_edit\nx|" .. vx .. "|\ny|" .. vy ..
    "|\nbuttonClicked|pullstock\n\n")
  local got = WaitInv(cid, 2500)
  if not got then                            -- bukan pemilik / stock kosong: beli
    WrenchTile(vx, vy)
    ExpectDialog(3000)
    SendPacket(2, "action|dialog_return\ndialog_name|vend_buyconfirm|\nx|" .. vx .. "|\ny|" .. vy ..
      "|\nbuyamount|250|\n")
    got = WaitInv(cid, 3000)
  end
  GhostHold = false
  return got
end

local function TakeFromDrop(cid)
  local ok, objects = pcall(Client.GetObjects)
  local target = nil
  if ok and type(objects) == "table" then
    for _, o in ipairs(objects) do
      if o.id == cid and o.pos then target = o break end
    end
  end
  if not target then
    Say("`4Drop UWS tidak ditemukan di world!")
    return false
  end
  GhostHold = true
  if GhostActive then SetGhost(false) end    -- ghost harus mati agar bisa mengambil item
  TelePath(math.floor(target.pos.x / 32), math.floor(target.pos.y / 32))
  Sleep(Cfg.DelayTake)
  local got = WaitInv(cid, 3000)
  GhostHold = false
  return got
end

local function AutoTakeConsumables()
  if not Cfg.TakeUWS or not Cfg.UseUWS then return end
  local t = now()
  if t < NextTakeCheck or t < TakeCooldown then return end
  NextTakeCheck = t + 2000
  for _, cid in ipairs(ConsumableID) do
    if inv(cid) < 1 then
      local got = false
      for _ = 1, 3 do
        if not Running or not InWorld() then return end
        got = Cfg.UseVending and TakeFromVending(cid) or (not Cfg.UseVending and TakeFromDrop(cid))
        if got then break end
        Sleep(1000)
      end
      if got then
        Say("`2Berhasil ambil UWS! ID=" .. cid)
      else
        Say("`4Gagal ambil UWS setelah 3 percobaan, coba lagi 60 detik lagi.")
        TakeCooldown = now() + 60000
      end
      SyncGhost()
      SoftNext = true
    end
  end
end

-- ============================================================
-- Farm & magplant
-- ============================================================
local function TileReady(t)
  local ex = t and t.extra
  if type(ex) == "table" then
    if ex.ready ~= nil then return ex.ready == true end
    if ex.progress ~= nil then return ex.progress == 1 end
  end
  return false
end

local function BuildOrder()
  local w = WorldInfo()
  if not w then return {} end
  PlantFar = Cfg.UseMRAY and 10 or 1
  PlantX = Cfg.MirrorPlant and (w.width - 1) or (w.width - PlantFar)

  local py = Cfg.PlantY
  if py <= 0 then
    local _, my = MyPos()
    py = my or 0
    local ref = SafeTile(20, py)
    if ref and ref.fg ~= 0 and ref.fg ~= Cfg.SeedID then py = py - 1 end
    Cfg.PlantY = py
    pcall(UI.Set, "f_PlantY", {value = tostring(py)})
    Say("PlantY otomatis: " .. py)
  end
  if py <= 0 then return {} end
  StartY = py % 2

  local x0, x1, xs = 0, PlantX, PlantFar
  local y0, y1, ys = py, StartY, -2
  if Cfg.MirrorPlant then
    x0, x1, xs = PlantX, 0, -PlantFar
    y0, y1, ys = StartY, py, 2
  end

  local cols = {}
  for x = x0, x1, xs do
    local col = {}
    for y = y0, y1, ys do
      local t1, t2 = SafeTile(x, y), SafeTile(x, y + 1)
      local fg1, fg2 = t1 and t1.fg or -1, t2 and t2.fg or -1
      if fg1 == Cfg.SeedID or (fg1 == 0 and fg2 ~= 0) then
        col[#col + 1] = {x = x, y = y}
      end
    end
    if #col > 0 then cols[#cols + 1] = col end
  end

  local list = {}
  if Cfg.VerticalPlant then
    for i, col in ipairs(cols) do
      if i % 2 == 0 then
        for j = #col, 1, -1 do list[#list + 1] = col[j] end
      else
        for j = 1, #col do list[#list + 1] = col[j] end
      end
    end
  else
    local rows, ys2 = {}, {}
    for _, col in ipairs(cols) do
      for _, t in ipairs(col) do
        if not rows[t.y] then rows[t.y] = {} ys2[#ys2 + 1] = t.y end
        table.insert(rows[t.y], t)
      end
    end
    table.sort(ys2, function(a, b) if Cfg.MirrorPlant then return a < b end return a > b end)
    for i, y in ipairs(ys2) do
      local r = rows[y]
      table.sort(r, function(a, b) return a.x < b.x end)
      if i % 2 == 0 then
        for j = #r, 1, -1 do list[#list + 1] = r[j] end
      else
        for j = 1, #r do list[#list + 1] = r[j] end
      end
    end
  end
  return list
end

local function ScanMag()
  local tiles, w = {}, WorldInfo()
  if not w then return tiles end
  local function match(t) return t.fg == 5638 and (Cfg.MagBG == 0 or t.bg == Cfg.MagBG) end
  for cy = 0, w.height - 1, 100 do
    for cx = 0, w.width - 1, 100 do
      local cw, ch = math.min(100, w.width - cx), math.min(100, w.height - cy)
      local okc, list = pcall(Client.GetTiles, cx, cy, cw, ch)
      if okc and type(list) == "table" then
        for _, t in ipairs(list) do
          if match(t) then tiles[#tiles + 1] = {x = t.x, y = t.y} end
        end
      else
        for y = cy, cy + ch - 1 do
          for x = cx, cx + cw - 1 do
            local t = SafeTile(x, y)
            if t and match(t) then tiles[#tiles + 1] = {x = x, y = y} end
          end
        end
      end
      Sleep(0)
    end
  end
  table.sort(tiles, function(a, b) if a.y ~= b.y then return a.y < b.y end return a.x < b.x end)
  return tiles
end

local function Count(kind)
  local n = 0
  for _, tile in ipairs(Order) do
    local t = SafeTile(tile.x, tile.y)
    local fg = t and t.fg or -1
    if kind == "ready" then
      if fg == Cfg.SeedID and TileReady(t) then n = n + 1 end
    elseif kind == "empty" then
      if fg == 0 then n = n + 1 end
    elseif kind == "seed" then
      if fg == Cfg.SeedID then n = n + 1 end
    end
  end
  return n
end

-- respawn tanpa jalan ke checkpoint: dari titik respawn langsung menuju magplant
local function RespawnForMag()
  Say("`2Respawn sebelum ganti magplant...")
  GhostHold = true
  if GhostActive then SetGhost(false) end
  SendPacket(2, "action|respawn\n")
  GhostActive = false
  Sleep(Cfg.DelayRespawn)
  GhostHold = false
  SyncGhost()
  SpeedHit = false
end

-- jalan kaki (FindPath) ke magplant, tanpa hop/teleport
local function WalkToMag(m)
  if SoftMove(m.x, m.y, nil, Cfg.SoftTimeoutSec) then return true end
  if not Running or SpeedHit or not InWorld() then return false end
  return SoftMove(m.x, m.y - 1, nil, Cfg.MoveTimeoutSec)
end

local function TakeRemote()
  if #Mag == 0 then
    Say("`4Magplant tidak ditemukan (cek MagBG)")
    Running = false
    return
  end
  if MagSwitch and Cfg.RespawnOnMagSwitch then RespawnForMag() end
  MagSwitch = false

  -- cek magplant berurutan; yang kosong dilewati tanpa balik ke farm
  for _ = 1, #Mag do
    if not Running or not InWorld() or SpeedHit then return end
    if Now > #Mag then Now = 1 end
    local m = Mag[Now]
    Say("Ambil remote [" .. Now .. "/" .. #Mag .. "]")
    Overlay("Taking Remote...")
    if not WalkToMag(m) then
      if SpeedHit or not Running or not InWorld() then return end
      MagWalkFail = MagWalkFail + 1
      Say("`9Magplant " .. m.x .. "," .. m.y .. " belum tercapai")
      if MagWalkFail >= 2 then
        MagWalkFail = 0
        Now = Now < #Mag and Now + 1 or 1
        EmptyStreak = EmptyStreak + 1
      end
      return
    end
    MagWalkFail = 0
    Sleep(200)
    local mx, my = MyPos()
    MagDialog = nil
    ExpectDialog(5000)
    Raw({type = 3, value = 32, px = m.x, py = m.y, x = (mx or m.x) * 32, y = (my or m.y) * 32})
    local waited = 0
    while waited < 2000 and not MagDialog and Running do
      Sleep(100)
      waited = waited + 100
    end
    if MagDialog and (MagDialog:find("currently empty", 1, true) or MagDialog:find("is empty", 1, true)) then
      Say("`9Magplant [" .. Now .. "] kosong, lewati")
      Now = Now < #Mag and Now + 1 or 1
      EmptyStreak = EmptyStreak + 1
      Sleep(300)
    else
      ExpectDialog(3000)
      SendPacket(2, "action|dialog_return\ndialog_name|magplant_edit\nx|" .. m.x .. "|\ny|" .. m.y ..
        "|\nbuttonClicked|getRemote")
      Sleep(2000)
      RemoteEmpty, MagEmpty, Missed = false, false, 0
      SoftNext = true
      return
    end
  end
end

local function NextMag()
  Now = Now < #Mag and Now + 1 or 1
  EmptyStreak = EmptyStreak + 1
  RemoteEmpty, MagEmpty, Missed = true, false, 0
  MagSwitch = true
end

-- ============================================================
-- Hook game
-- ============================================================
local function OnVariant(v)
  local ev, v1, v2 = v[0], v[1], v[2]
  if ev == "OnDialogRequest" then
    if type(v1) == "string" and v1:find("magplant_edit", 1, true) then
      MagDialog = v1:gsub("`.", ""):lower()
      if Cfg.DebugMsg then
        for line in MagDialog:gmatch("[^\n]+") do Say("[mag] " .. line) end
      end
    end
    if now() < OwnDialogUntil then return false end
    return Cfg.HideDialogs and now() < ExpectUntil
  end
  if ev == "OnConsoleMessage" and type(v1) == "string" then
    if v1:find("No-Gem-Drop", 1, true) then GemLock = true end
    if v1:find("boringness.", 1, true) then
      if Cfg.AutoBuyCheats then BuyCheats() end
      CheatAt = now() + 2500                 -- kirim ulang Don't Drop Gems setelah cheat dibeli
    elseif v1:find("Cheat Menu", 1, true) then
      if now() - LastCheatSend > 8000 then CheatAt = now() end
    elseif not SpeedBusy then
      local l = v1:lower()
      if Cfg.DebugMsg and (l:find("cheat", 1, true) or l:find("speed", 1, true) or
                           l:find("hack", 1, true) or l:find("kick", 1, true)) then
        Say("`9[msg] " .. v1)
      end
      if (l:find("speed", 1, true) and (l:find("hack", 1, true) or l:find("cheat", 1, true) or
                                         l:find("fast", 1, true) or l:find("limit", 1, true))) or
         (l:find("for cheating of type:", 1, true) and v1:find(Nick, 1, true)) then
        SpeedHit = true
      end
    end
  elseif ev == "OnTalkBubble" and type(v2) == "string" then
    local bubble = v2:gsub("`.", ""):lower()
    if bubble:find("magplant", 1, true) and bubble:find("empty", 1, true) then MagEmpty = true end
  end
  return false
end

-- ============================================================
-- Fase & loop
-- ============================================================
local function Interrupted()
  return not Running or not InWorld() or RemoteEmpty or MagEmpty or SpeedHit
end

-- Arah hadap: non-mirror = kanan (32), mirror = kiri (48). MRAY mengenai tile ke arah hadap,
-- jadi arah harus dikirim sebelum SETIAP aksi (jalan ke kiri membuat avatar menghadap kiri).
local function FaceState() return Cfg.MirrorPlant and 48 or 32 end

local function SendAct(tile, mode)
  local state = Cfg.MirrorPlant and 48 or (mode == "harvest" and 18 or 32)
  local ax, ay = MyPos()                      -- posisi avatar sebenarnya, bukan posisi tile
  ax, ay = ax or tile.x, ay or tile.y
  Raw({state = FaceState(), x = ax * 32, y = ay * 32})   -- hadapkan arah dulu
  Raw({
    type = 3, value = mode == "plant" and 5640 or 18, state = state,
    x = ax * 32, y = ay * 32, px = tile.x, py = tile.y,
  })
end

-- Pastikan avatar benar-benar dekat tile sebelum beraksi (jangan beraksi dari jauh lalu skip)
local function EnsureAt(tile)
  for _ = 1, 3 do
    local mx, my = MyPos()
    if not mx or math.abs(mx - tile.x) + math.abs(my - tile.y) <= 1 or Interrupted() then return end
    TelePath(tile.x, tile.y)
    Sleep(100)
  end
end

-- Tunggu server mengisi tile dengan seed; ulangi di tile yang SAMA bila belum terisi (tidak lanjut/skip).
local function VerifyPlant(tile)
  for attempt = 1, Cfg.PlantRetry + 1 do
    local waited = 0
    while waited < Cfg.VerifyMs and Running and InWorld() and not MagEmpty and not SpeedHit do
      local ct = SafeTile(tile.x, tile.y)
      if ct and ct.fg == Cfg.SeedID then return true end
      Sleep(50)
      waited = waited + 50
    end
    if MagEmpty or SpeedHit or not Running or not InWorld() then return false end
    if attempt <= Cfg.PlantRetry then
      SendAct(tile, "plant")
      Sleep(20)
    end
  end
  return false
end

local function PassInner(mode)
  local prev = nil
  Missed, PassPlaced = 0, 0
  for _, tile in ipairs(Order) do
    if Interrupted() then return end
    local t = SafeTile(tile.x, tile.y)
    local fg = t and t.fg or -1
    local want = (mode == "plant" and fg == 0) or (mode == "harvest" and fg == Cfg.SeedID and TileReady(t))
    if want then
      if SoftNext then
        SoftNext = false
        if Cfg.SoftMove then SoftMove(tile.x, tile.y, "lanjut kerja") end
        if Interrupted() then return end
      end
      TelePath(tile.x, tile.y)
      EnsureAt(tile)
      if Interrupted() then return end
      Sleep(mode == "plant" and Cfg.DelayPlant or Cfg.DelayHarvest)
      t = SafeTile(tile.x, tile.y)
      fg = t and t.fg or -1
      local still = (mode == "plant" and fg == 0) or (mode == "harvest" and fg == Cfg.SeedID and TileReady(t))
      if still then
        SendAct(tile, mode)
        Sleep(20)
        LastTile = {x = tile.x, y = tile.y}
        PassPlaced = PassPlaced + 1
        if mode == "harvest" then HarvestedAny = true end
        if mode == "plant" then
          if Cfg.StrictPlant then
            if VerifyPlant(tile) then
              Missed, EmptyStreak = 0, 0
            else
              if MagEmpty or SpeedHit or not Running then return end
              Missed = Missed + 1
              Say("`9Tile " .. tile.x .. "," .. tile.y .. " belum terisi setelah " ..
                  (Cfg.PlantRetry + 1) .. " percobaan, lanjut")
            end
          elseif prev then          -- mode lama: cek tile sebelumnya (toleran lag)
            local pt = SafeTile(prev.x, prev.y)
            if pt and pt.fg == Cfg.SeedID then
              Missed, EmptyStreak = 0, 0
            else
              Missed = Missed + 1
            end
          end
          prev = tile
          if Missed >= Cfg.MissLimit then NextMag() return end
        end
      end
    end
  end
end

local function Pass(mode)
  StrictMove = (mode == "plant" and Cfg.StrictPlant) or false
  PassInner(mode)
  StrictMove = false
end

-- Emoji kustom untuk embed webhook (ganti ID jika ingin memakai emoji server sendiri)
local EMO = {
  -- format emoji statis: <:nama:ID>   |   emoji animasi: <a:nama:ID>
  verify    = "<a:verify:1583078926794891334>",
  account   = "<a:online:1583075947504992306>",
  npc       = "<:npc:1583080748242706552>",       -- ikon di depan nama akun
  world     = "<a:world:1583077275052810330>",
  mag       = "<:magplant:1569531547210481714>",
  remote    = "<:ptht:1583070295659380767>",      -- PTHT Count
  consume   = "<:consume:1583079268764876810>",
  songpyeon = "<:songpyeon:1583079324800786543>",
  clover    = "<:clover:1583079474227056791>",
  gems      = "<:gems:1583079384011513866>",
  uws       = "<:uws:1583079420594360340>",
  stopwatch = "<a:stopwatch:1583076464600031353>",
}

-- format waktu panjang seperti di embed: "6 minute 1 second"
local function FTimeW(sec)
  sec = math.floor(tonumber(sec) or 0)
  local d, h = math.floor(sec / 86400), math.floor(sec % 86400 / 3600)
  local m, x = math.floor(sec % 3600 / 60), math.floor(sec % 60)
  if d > 0 then return string.format("%d day %d hour %d minute %d second", d, h, m, x) end
  if h > 0 then return string.format("%d hour %d minute %d second", h, m, x) end
  if m > 0 then return string.format("%d minute %d second", m, x) end
  return string.format("%d second", x)
end

-- embed PTHT LOG: Account, World, Magplant, PTHT Count, Consumables, Current Gems, UWS, Avg. Time PTHT
local function EmbedJSON(duration)
  math.randomseed(os.time() + PTHT)
  local function F(name, value)
    return '{"name":"' .. name .. '","value":"' .. value .. '","inline":false}'
  end
  local world = WorldName ~= "" and WorldName or "-"
  local gems = GetGems()
  local profit = gems - (PTHTGems or gems)
  local gemsText = Nmek(gems) .. " (" .. (profit >= 0 and "+" or "-") .. Nmek(math.abs(profit)) .. ")"
  local fields = {
    F(EMO.account .. " Account", EMO.npc .. " " .. jesc(Nick)),
    F(EMO.world .. " World", jesc(world)),
    F(EMO.mag .. " Magplant", Now .. " / " .. #Mag),
    F(EMO.remote .. " PTHT Count", PTHT .. " / " .. (Cfg.TotalPTHT > 0 and Cfg.TotalPTHT or "~")),
    F(EMO.consume .. " Consumables", inv(1056) .. " " .. EMO.songpyeon .. " " .. inv(528) .. " " .. EMO.clover),
    F(EMO.gems .. " Total Gems (Profit Gems/PTHT)", gemsText),
    F(EMO.uws .. " UWS", inv(12600) .. " !"),
    F(EMO.stopwatch .. " Avg. Time PTHT", FTimeW(duration)),
  }
  local brand = tostring(Cfg.WebhookBrand or "")
  if brand == "" then brand = "PTHT" end
  return '{"embeds":[{"title":"' .. EMO.verify .. ' ' .. jesc(brand) .. ' PTHT | PTHT LOG",' ..
    '"fields":[' .. table.concat(fields, ",") .. '],' ..
    '"footer":{"text":"Uptime : ' .. FTimeW(os.time() - StartTime) .. '"},' ..
    '"color":' .. math.random(0, 16777215) .. '}]}'
end

local function Report()
  local duration = os.time() - PTHTStart
  PTHTStart = os.time()
  Say(string.format("`2PTHT %d%s selesai | %s | UWS %d | gems %s",
    PTHT, Cfg.TotalPTHT > 0 and ("/" .. Cfg.TotalPTHT) or "", FTime(duration), inv(12600), Nmek(GetGems())))
  SendPacket(2, "action|input\n|text|`2" .. PTHT .. " `8PTHT Done")
  SendWebhook(EmbedJSON(duration))
  PTHTGems = GetGems()                       -- mulai hitung putaran berikutnya
end

local function PlantPhase()
  Overlay("Planting...")
  Pass("plant")
  if Interrupted() then return end
  local placed = PassPlaced
  local limit = Cfg.MissTree / 10
  if Count("empty") > limit then return end
  Sleep(700)                                -- cek ulang, data tile bisa telat
  if Count("empty") > limit then return end
  if Cfg.FillGaps then                      -- isi tile yang terlewat sebelum UWS / lanjut
    local prevEmpty = Count("empty")
    for sweep = 1, Cfg.GapSweeps do
      if prevEmpty == 0 or Interrupted() then break end
      Say("`9Isi " .. prevEmpty .. " tile kosong (sapuan " .. sweep .. ")")
      Pass("plant")
      placed = placed + PassPlaced
      if Interrupted() then return end
      Sleep(700)
      local e = Count("empty")
      if e >= prevEmpty then break end      -- tidak ada kemajuan, jangan berputar terus
      prevEmpty = e
    end
  end
  if not Cfg.UseUWS then
    -- akun ke-2: respawn hanya jika baru menanam sesuatu, lalu terus cek farm
    if Cfg.AutoRespawn and placed > 0 then DoRespawn("setelah planting") end
    Sleep(Cfg.DelayUWS)
    return
  end
  SprayUWS = SprayUWS + 1
  Overlay("`2" .. SprayUWS .. " `wUWS Used")
  Say("`2Planting selesai, UWS ke-" .. SprayUWS)
  ExpectDialog(3000)
  SendPacket(2, "action|dialog_return\ndialog_name|ultraworldspray")
  -- ghost mati selama respawn + menuju checkpoint, ditahan sampai pohon siap dipanen
  if Cfg.AutoRespawn then DoRespawn("setelah UWS", true) end
  Sleep(Cfg.DelayUWS)
  GhostHold = false
  Phase = "harvest"
end

local function HarvestPhase()
  if not Cfg.UseUWS then Phase = "plant" return end   -- akun ke-2 tidak memanen
  Overlay("Harvesting...")
  Pass("harvest")
  if Interrupted() then return end
  if Count("ready") > 0 then return end
  Sleep(500)
  if Count("ready") > 0 then return end
  if HarvestedAny then
    HarvestedAny = false
    PTHT = PTHT + 1
    Report()
    if Cfg.TotalPTHT > 0 and PTHT >= Cfg.TotalPTHT then
      Say("`2Target " .. Cfg.TotalPTHT .. " PTHT tercapai!")
      WebhookText("PTHT " .. PTHT .. "X Is DONE!")
      Running = false
      return
    end
    Phase = "plant"
    if Cfg.AutoRespawn then DoRespawn("setelah harvest") end
    return
  end
  Phase = "plant"
end

local function Reenter()
  GhostActive = false                       -- ghost hilang saat keluar world
  Say("`9Reconnect ke " .. WorldName)
  WebhookText(Nick .. " PTHT Reconnecting...")
  Overlay("Entering World...")
  SendPacket(3, "action|join_request\nname|" .. WorldName .. "\ninvitedWorld|0")
  Sleep(Cfg.DelayEntering)
  for _ = 1, 60 do
    if InWorld() or not Running then break end
    Sleep(500)
  end
  if InWorld() then
    Sleep(1000)
    Order = BuildOrder()
    Mag = ScanMag()
    RemoteEmpty, MagEmpty = true, false
    SoftNext = true
    EnsureNoGemDrop("setelah reconnect", 1)
  end
end

-- ============================================================
-- GUI
-- ============================================================
local WIN = "ptht"
local Bound, Buttons = {}, {}
local uid = 0
local function nid(p) uid = uid + 1 return p .. uid end

UI.Window(WIN, {title = "PTHT CGT", width = 420, height = 900})

local function Head(text)
  UI.Separator(nid("sep"), {parent = WIN})
  UI.Text(nid("hd"), {parent = WIN, text = "=== " .. text:upper() .. " ==="})
end

local function Check(key, label, same)
  local id = "c_" .. key
  if same then UI.SameLine(nid("sl"), {parent = WIN}) end
  UI.Checkbox(id, {parent = WIN, text = label, value = Cfg[key] and true or false})
  Bound[id] = {key = key, kind = "bool"}
end

local Step = {
  DelayPlant = 10, DelayHarvest = 10, DelayUWS = 500, DelayEntering = 500,
  StepDelay = 10, MissTree = 100, EmptyStopSec = 10,
  DelayRespawn = 500, DelayAfterRespawn = 500, DelayTake = 100,
}

local function Btn(id, label, fn, same)
  if same then UI.SameLine(nid("sl"), {parent = WIN}) end
  UI.Button(id, {parent = WIN, text = label})
  Buttons[id] = fn
end

local function Adjust(key, delta)
  local v = math.max(0, toint(Cfg[key]) + delta)
  Cfg[key] = v
  pcall(UI.Set, "f_" .. key, {value = tostring(v)})
  if (key == "PlantY" or key == "SeedID") and InWorld() then
    Order = BuildOrder()
    Overlay("`2" .. key .. ": " .. v .. " (" .. #Order .. " tiles)")
  end
end

local function Field(key, label, kind)
  local id = "f_" .. key
  UI.Text(nid("lb"), {parent = WIN, text = label})
  UI.Input(id, {parent = WIN, value = tostring(Cfg[key])})
  Bound[id] = {key = key, kind = kind}
  if kind == "int" then
    local step = Step[key] or 1
    Btn("b_dec_" .. key, "-", function() Adjust(key, -step) end, true)
    Btn("b_inc_" .. key, "+", function() Adjust(key, step) end, true)
  end
end

local function RefreshUI()
  for id, b in pairs(Bound) do
    if b.kind == "bool" then
      pcall(UI.Set, id, {value = Cfg[b.key] and true or false})
    else
      pcall(UI.Set, id, {value = tostring(Cfg[b.key])})
    end
  end
end

local function Capture(kx, ky, label)
  local x, y = MyPos()
  if not x then Overlay("`4Can't read position") return end
  Cfg[kx], Cfg[ky] = x, y
  pcall(UI.Set, "f_" .. kx, {value = tostring(x)})
  pcall(UI.Set, "f_" .. ky, {value = tostring(y)})
  Overlay("`2" .. label .. " saved: " .. x .. ", " .. y)
end

-- ===== banner & dashboard (gaya Growscan: ringkasan live + hasil scan farm) =====
UI.Text("h_title", {parent = WIN, text = "PTHT CGT  |  Plant - Harvest - UWS"})
UI.Text("h_sub", {parent = WIN, text = "Farm monitor - live scan"})
UI.Separator("h_sep1", {parent = WIN})
UI.Text("d_state", {parent = WIN, text = "STOPPED"})
UI.Text("d_prog", {parent = WIN, text = "PTHT 0/0"})
UI.Text("d_world", {parent = WIN, text = "World: -"})
UI.Separator("h_sep2", {parent = WIN})
UI.Text("d_ready", {parent = WIN, text = "Ready    0"})
UI.Text("d_grow", {parent = WIN, text = "Growing  0"})
UI.Text("d_empty", {parent = WIN, text = "Empty    0"})
UI.Separator("h_sep3", {parent = WIN})
UI.Text("d_stock", {parent = WIN, text = "UWS 0 | Songpyeon 0 | Clover 0"})
UI.Text("d_gems", {parent = WIN, text = "Gems 0"})
UI.Text("d_time", {parent = WIN, text = "Uptime 0s"})
UI.Separator("h_sep4", {parent = WIN})

-- kontrol & status
Btn("b_start", "Start PTHT", function()
  if Running or StartRequested then Overlay("`9Script already running")
  else StartRequested = true end
end)
Btn("b_stop", "Stop PTHT", function()
  if Running then
    Running = false
    Say("`4Stop requested")
  else
    Overlay("`9Script not running")
  end
end, true)
Btn("b_defaults", "Defaults", function()
  for k, v in pairs(Defaults) do Cfg[k] = v end
  RefreshUI()
  Overlay("`2Defaults restored")
end, true)
Btn("b_test_hook_top", "Test Webhook", function() TestHook = true end)
Btn("b_open_menu", "Open Menu", function() DlgQueue[#DlgQueue + 1] = {open = "main"} end, true)

Head("Log")
for i = 1, 6 do UI.Text("log" .. i, {parent = WIN, text = " "}) end

Head("Farm")
Field("SeedID", "SeedID", "int")
Field("MagBG", "Magplant BG ID (0 = semua)", "int")
Field("PlantY", "PlantY (0 = auto)", "int")
Btn("b_cap_y", "Save PlantY", function()
  local px, py = MyPos()
  if not py then Overlay("`4Can't read position") return end
  local t = SafeTile(20, py)
  if t and t.fg ~= 0 and t.fg ~= Cfg.SeedID then py = py - 1 end
  Cfg.PlantY = py
  pcall(UI.Set, "f_PlantY", {value = tostring(py)})
  if InWorld() then Order = BuildOrder() end
  Overlay("`2PlantY: " .. py .. " (" .. #Order .. " tiles)")
end)
Check("VerticalPlant", "VerticalPlant")
Check("UseMRAY", "UseMRAY", true)
Check("MirrorPlant", "MirrorPlant (2acc)", true)
Field("MissTree", "MissTree (recommended 1000)", "int")
Field("MissLimit", "MissLimit (gagal tanam -> ganti mag)", "int")
Check("RespawnOnMagSwitch", "Respawn sebelum ganti magplant")
Check("StrictPlant", "StrictPlant (berurutan, verifikasi tiap tile, tidak skip)")
Field("PlantRetry", "PlantRetry (ulang di tile yang sama)", "int")
Field("VerifyMs", "VerifyMs (tunggu konfirmasi, ms)", "int")
Check("FillGaps", "FillGaps (isi tile kosong sebelum UWS)")
Field("GapSweeps", "GapSweeps (maks sapuan)", "int")

Head("Target & Delay")
Field("StartCount", "StartCount", "int")
Field("TotalPTHT", "TotalPTHT (0 = tanpa batas)", "int")
Field("DelayPlant", "DelayPlant (ms, 80+)", "int")
Field("DelayHarvest", "DelayHarvest (ms, 200+)", "int")
Check("UseUWS", "UseUWS (matikan untuk akun ke-2)")
Field("DelayUWS", "DelayUWS (ms)", "int")
Field("DelayEntering", "DelayEntering (ms)", "int")

Head("Movement")
Check("FindPathMove", "FindPathMove (jalan perlahan, bukan teleport)")
Field("StepTiles", "StepTiles (hop kecil maks, tile)", "int")
Field("MoveTimeoutSec", "Batas FindPath per perpindahan (detik)", "int")
Field("MaxTPS", "MaxTPS (tile/detik, 0 = tanpa batas)", "int")
Field("StepDelay", "StepDelay (ms)", "int")

Head("Gerak Aman & Speedhack")
Check("SoftMove", "SoftMove (jalan perlahan setelah respawn/reconnect)")
Field("SpeedPauseSec", "Diam saat speedhack (detik)", "int")
Field("SoftTimeoutSec", "Batas jalan perlahan (detik)", "int")
Check("DebugMsg", "Debug: cetak pesan cheat/speed di console")

Head("Respawn & CheckPoint")
Check("AutoRespawn", "AutoRespawn (setelah UWS / harvest)")
Field("PointX", "PointX", "int")
Field("PointY", "PointY", "int")
Btn("b_cap_point", "Save CheckPoint position", function() Capture("PointX", "PointY", "CheckPoint") end)
Field("DelayRespawn", "DelayRespawn (ms)", "int")
Field("DelayAfterRespawn", "DelayAfterRespawn (ms)", "int")

Head("Consumable & Cheat")
Check("ConsumeLucky", "ConsumeLucky (Clover / Songpyeon)")
Check("AutoBuyCheats", "AutoBuyCheats")
Check("TakeUWS", "TakeUWS (ambil otomatis saat habis)")
Check("UseVending", "Use Vending (kosong = ambil dari drop)", true)
Field("VendingX", "VendingX", "int")
Field("VendingY", "VendingY", "int")
Btn("b_cap_vend", "Save Vending position", function() Capture("VendingX", "VendingY", "Vending") end)
Field("DelayTake", "DelayTake (ms)", "int")

Head("Automation")
Check("AutoGhost", "Auto Ghost (jaga ON, nyala lagi setelah reconnect)")
Check("HideDialogs", "Sembunyikan dialog yang dipicu script")
Field("EmptyStopSec", "Stop jika semua mag kosong (detik)", "int")

Head("Webhook Discord")
Check("WebhookPTHT", "Enable WebhookPTHT")
Field("WebhookUrl", "Webhook URL", "str")
Field("WebhookBrand", "Nama brand (judul embed)", "str")
Field("DiscordID", "Discord ID (mention)", "str")
Btn("b_test_hook", "Test Webhook", function() TestHook = true end)

AddHook("OnUI", "ptht_ui", function(id, event, value)
  local b = Bound[id]
  if b then
    if event == "close" then return end
    local c = UI.Get(id)
    local val = c and c.value
    if val == nil then val = value end
    if b.kind == "bool" then
      Cfg[b.key] = truthy(val)
    elseif b.kind == "int" then
      local n = tonumber(val)
      if n then Cfg[b.key] = math.max(0, math.floor(n)) end
    else
      Cfg[b.key] = tostring(val or "")
    end
  elseif event == "click" and Buttons[id] then
    Buttons[id]()
  end
end)

local function Bar(frac, w)
  frac = math.max(0, math.min(1, frac or 0))
  w = w or 20
  local n = math.floor(frac * w + 0.5)
  return "[" .. string.rep("#", n) .. string.rep("-", w - n) .. "]"
end

local TextCache = {}
local function SetText(id, text)
  if TextCache[id] ~= text then
    TextCache[id] = text
    pcall(UI.Set, id, {text = text})
  end
end

-- hasil scan farm (dihitung maksimal tiap 1.5 detik agar ringan)
local Stats = {ready = 0, grow = 0, empty = 0, total = 0, at = -100000, stock = "", gems = 0}
local function ScanStats()
  if now() - Stats.at < 1500 then return end
  Stats.at = now()
  local r, g, e, tot = 0, 0, 0, 0
  if InWorld() then
    for _, tile in ipairs(Order) do
      local t = SafeTile(tile.x, tile.y)
      local fg = t and t.fg or -1
      if fg == Cfg.SeedID then
        if TileReady(t) then r = r + 1 else g = g + 1 end
      elseif fg == 0 then
        e = e + 1
      end
      tot = tot + 1
    end
    Stats.stock = "UWS " .. inv(12600) .. " | Songpyeon " .. inv(1056) .. " | Clover " .. inv(528)
    Stats.gems = GetGems()
  end
  Stats.ready, Stats.grow, Stats.empty, Stats.total = r, g, e, tot
end

local lastUI = -100000
local function UpdateStatus()
  if now() - lastUI < 500 then return end
  lastUI = now()
  ScanStats()

  local state = Running and "RUNNING" or "STOPPED"
  if Running then state = state .. " | " .. Phase:upper() end
  state = state .. " | Ghost " .. (GhostActive and "ON" or "OFF")
  SetText("d_state", state)

  local total = Cfg.TotalPTHT
  if total > 0 then
    SetText("d_prog", "PTHT " .. PTHT .. "/" .. total .. "  " .. Bar(PTHT / total, 18))
  else
    SetText("d_prog", "PTHT " .. PTHT .. " (tanpa batas)")
  end
  SetText("d_world", "World: " .. (WorldName ~= "" and WorldName or "-") ..
    " | Mag " .. Now .. "/" .. #Mag .. " | PlantY " .. Cfg.PlantY)

  local tot = math.max(Stats.total, 1)
  local function row(label, n)
    return string.format("%-8s %4d  %s %3d%%", label, n, Bar(n / tot, 14), math.floor(n / tot * 100 + 0.5))
  end
  SetText("d_ready", row("Ready", Stats.ready))
  SetText("d_grow", row("Growing", Stats.grow))
  SetText("d_empty", row("Empty", Stats.empty))

  SetText("d_stock", Stats.stock ~= "" and Stats.stock or "UWS - | Songpyeon - | Clover -")
  local gems = Stats.gems
  if Running then
    local profit = gems - StartGems
    local sg = profit >= 0 and "+" or "-"
    local perHour = math.abs(profit) / (math.max(os.time() - StartTime, 1) / 3600)
    SetText("d_gems", "Gems " .. Nmek(gems) .. " | " .. sg .. Nmek(math.abs(profit)) ..
      " (" .. sg .. Nmek(perHour) .. "/jam)")
  else
    SetText("d_gems", "Gems " .. Nmek(gems))
  end

  if Running then
    local done = PTHT - Cfg.StartCount
    local up = os.time() - StartTime
    local line = "Uptime " .. FTime(up)
    if done > 0 then
      local avg = up / done
      line = line .. " | Avg " .. FTime(avg)
      if total > 0 and PTHT < total then line = line .. " | ETA " .. FTime(avg * (total - PTHT)) end
    end
    SetText("d_time", line)
  else
    SetText("d_time", "Uptime -")
  end

  for i = 1, 6 do
    SetText("log" .. i, LogRing[#LogRing - 6 + i] or " ")
  end
end

-- ============================================================
-- Menu dialog gaya "World Stats" Growtopia.
-- Buka dengan mengetik /ptht di chat atau tombol "Open Menu" di window.
-- ============================================================
local DLG_ICON = 5640

local PAGES = {
  {id = "farm", btn = "btn_farm", label = "Farm Settings",
   extra = {"btn_setplanty", "Auto Set PlantY (posisi sekarang)"}, items = {
    {"int", "SeedID", "SeedID"},
    {"int", "MagBG", "Magplant BG ID (0 = semua)"},
    {"int", "PlantY", "PlantY (0 = auto)"},
    {"bool", "VerticalPlant", "VerticalPlant"},
    {"bool", "UseMRAY", "UseMRAY"},
    {"bool", "MirrorPlant", "MirrorPlant (2acc)"},
    {"int", "MissTree", "MissTree (recommended 1000)"},
    {"int", "MissLimit", "MissLimit (gagal tanam -> ganti mag)"},
    {"bool", "RespawnOnMagSwitch", "Respawn sebelum ganti magplant"},
    {"bool", "StrictPlant", "StrictPlant (berurutan, tidak skip)"},
    {"int", "PlantRetry", "PlantRetry"},
    {"int", "VerifyMs", "VerifyMs"},
    {"bool", "FillGaps", "FillGaps (isi tile kosong sebelum UWS)"},
    {"int", "GapSweeps", "GapSweeps (maks sapuan)"},
  }},
  {id = "target", btn = "btn_target", label = "Target & Delay", items = {
    {"int", "StartCount", "StartCount"},
    {"int", "TotalPTHT", "TotalPTHT (0 = tanpa batas)"},
    {"int", "DelayPlant", "DelayPlant (ms)"},
    {"int", "DelayHarvest", "DelayHarvest (ms)"},
    {"bool", "UseUWS", "UseUWS (matikan untuk akun ke-2)"},
    {"int", "DelayUWS", "DelayUWS (ms)"},
    {"int", "DelayEntering", "DelayEntering (ms)"},
  }},
  {id = "move", btn = "btn_move", label = "Movement & Speedhack", items = {
    {"bool", "FindPathMove", "FindPathMove (jalan perlahan)"},
    {"int", "StepTiles", "StepTiles"},
    {"int", "MoveTimeoutSec", "Batas FindPath (detik)"},
    {"int", "MaxTPS", "MaxTPS (tile/detik, 0 = bebas)"},
    {"int", "StepDelay", "StepDelay (ms)"},
    {"bool", "SoftMove", "SoftMove (setelah respawn/reconnect)"},
    {"int", "SpeedPauseSec", "Diam saat speedhack (detik)"},
    {"int", "SoftTimeoutSec", "Batas jalan perlahan (detik)"},
    {"bool", "DebugMsg", "Debug pesan cheat/speed"},
  }},
  {id = "respawn", btn = "btn_respawn", label = "Respawn & CheckPoint",
   extra = {"btn_setpoint", "Auto Set CheckPoint (posisi sekarang)"}, items = {
    {"bool", "AutoRespawn", "AutoRespawn"},
    {"int", "PointX", "PointX"},
    {"int", "PointY", "PointY"},
    {"int", "DelayRespawn", "DelayRespawn (ms)"},
    {"int", "DelayAfterRespawn", "DelayAfterRespawn (ms)"},
  }},
  {id = "cons", btn = "btn_cons", label = "Consumable & Cheat", items = {
    {"bool", "ConsumeLucky", "ConsumeLucky (Clover/Songpyeon)"},
    {"bool", "AutoBuyCheats", "AutoBuyCheats"},
    {"bool", "TakeUWS", "TakeUWS"},
    {"bool", "UseVending", "Use Vending (kosong = dari drop)"},
    {"int", "VendingX", "VendingX"},
    {"int", "VendingY", "VendingY"},
    {"int", "DelayTake", "DelayTake (ms)"},
  }},
  {id = "auto", btn = "btn_auto", label = "Automation", items = {
    {"bool", "AutoGhost", "Auto Ghost"},
    {"bool", "HideDialogs", "Sembunyikan dialog yang dipicu script"},
    {"int", "EmptyStopSec", "Stop jika semua mag kosong (detik)"},
  }},
  {id = "web", btn = "btn_web", label = "Webhook Discord", items = {
    {"bool", "WebhookPTHT", "Enable WebhookPTHT"},
    {"str", "WebhookUrl", "Webhook URL"},
    {"str", "WebhookBrand", "Nama brand (judul embed)"},
    {"str", "DiscordID", "Discord ID (mention)"},
  }},
}

local function clean(v) return (tostring(v):gsub("|", "/"):gsub("\n", " ")) end

local function ShowDialog(d)
  OwnDialogUntil = now() + 800
  ExpectUntil = 0
  local ok = pcall(SendVariantList, {[0] = "OnDialogRequest", [1] = d})
  if not ok then pcall(Client.ShowDialog, d) end
end

local function MainDialog()
  local total = Cfg.TotalPTHT
  local state = Running and ("`2RUNNING `w(" .. Phase .. ")") or "`4STOPPED"
  local d = {
    "set_default_color|`o",
    "add_label_with_icon|big|`wPTHT CGT|left|" .. DLG_ICON .. "|",
    "add_textbox|`wThis amazing script plants, harvests and sprays your farm automatically!|",
    "add_spacer|small|",
    "add_textbox|`wState: " .. state .. " `w| Ghost " .. (GhostActive and "ON" or "OFF") .. "|",
    "add_textbox|`wPTHT: `2" .. PTHT .. "`w / " .. (total > 0 and total or "~") ..
      " | Mag " .. Now .. "/" .. #Mag .. "|",
    "add_textbox|`wWorld: `2" .. clean(WorldName ~= "" and WorldName or "-") .. "|",
    "add_spacer|small|",
    "add_button|btn_scan|Farm Scan|noflags|0|0|",
  }
  for _, pg in ipairs(PAGES) do
    d[#d + 1] = "add_button|" .. pg.btn .. "|" .. pg.label .. "|noflags|0|0|"
  end
  d[#d + 1] = "add_spacer|small|"
  d[#d + 1] = Running and "add_button|btn_stop|`4Stop PTHT|noflags|0|0|"
                        or "add_button|btn_start|`2Start PTHT|noflags|0|0|"
  d[#d + 1] = "add_quick_exit|"
  d[#d + 1] = "end_dialog|ptht_main||Close|"
  return table.concat(d, "\n") .. "\n"
end

local function ScanDialog()
  if #Order == 0 and Cfg.PlantY > 0 and InWorld() then Order = BuildOrder() end
  Stats.at = -100000
  ScanStats()
  local tot = math.max(Stats.total, 1)
  local function row(color, label, n)
    return "add_textbox|" .. color .. string.format("%-8s", label) .. "`w " .. n .. "  " ..
      Bar(n / tot, 16) .. " " .. math.floor(n / tot * 100 + 0.5) .. "%|"
  end
  local gems = Stats.gems
  local d = {
    "set_default_color|`o",
    "add_label_with_icon|big|`wFarm Scan|left|" .. DLG_ICON .. "|",
    "add_textbox|`wThis amazing block can show the stats for the whole farm!|",
    "add_spacer|small|",
    row("`2", "Ready", Stats.ready),
    row("`e", "Growing", Stats.grow),
    row("`4", "Empty", Stats.empty),
    "add_spacer|small|",
    "add_textbox|`w" .. clean(Stats.stock ~= "" and Stats.stock or "UWS - | Songpyeon - | Clover -") .. "|",
  }
  if Running then
    local profit = gems - StartGems
    local sg = profit >= 0 and "+" or "-"
    local up = os.time() - StartTime
    local perHour = math.abs(profit) / (math.max(up, 1) / 3600)
    d[#d + 1] = "add_textbox|`wGems `2" .. Nmek(gems) .. "`w | " .. sg .. Nmek(math.abs(profit)) ..
      " (" .. sg .. Nmek(perHour) .. "/jam)|"
    local line = "Uptime " .. FTime(up)
    local done = PTHT - Cfg.StartCount
    if done > 0 then
      local avg = up / done
      line = line .. " | Avg " .. FTime(avg)
      if Cfg.TotalPTHT > 0 and PTHT < Cfg.TotalPTHT then
        line = line .. " | ETA " .. FTime(avg * (Cfg.TotalPTHT - PTHT))
      end
    end
    d[#d + 1] = "add_textbox|`w" .. clean(line) .. "|"
  else
    d[#d + 1] = "add_textbox|`wGems `2" .. Nmek(gems) .. "|"
  end
  d[#d + 1] = "add_spacer|small|"
  d[#d + 1] = "add_label|small|`wLog|left|"
  for i = 1, 6 do
    local l = LogRing[#LogRing - 6 + i]
    if l then d[#d + 1] = "add_smalltext|" .. clean(l) .. "|" end
  end
  d[#d + 1] = "add_spacer|small|"
  d[#d + 1] = "add_button|btn_refresh|Refresh|noflags|0|0|"
  d[#d + 1] = "add_quick_exit|"
  d[#d + 1] = "end_dialog|ptht_scan||Back|"
  return table.concat(d, "\n") .. "\n"
end

local function PageDialog(page)
  local d = {
    "set_default_color|`o",
    "add_label_with_icon|big|`w" .. page.label .. "|left|" .. DLG_ICON .. "|",
    "add_spacer|small|",
  }
  for _, it in ipairs(page.items) do
    local kind, key, label = it[1], it[2], it[3]
    if kind == "bool" then
      d[#d + 1] = "add_checkbox|" .. key .. "|" .. label .. "|" .. (Cfg[key] and "1" or "0") .. "|"
    else
      d[#d + 1] = "add_text_input|" .. key .. "|" .. label .. "|" .. clean(Cfg[key] or "") .. "|" ..
        (kind == "str" and 200 or 9) .. "|"
    end
  end
  if page.extra then
    local px, py = MyPos()
    d[#d + 1] = "add_spacer|small|"
    d[#d + 1] = "add_textbox|`wPosisi sekarang: `2" .. (px and (px .. ", " .. py) or "-") .. "|"
    d[#d + 1] = "add_button|" .. page.extra[1] .. "|" .. page.extra[2] .. "|noflags|0|0|"
  end
  d[#d + 1] = "add_quick_exit|"
  d[#d + 1] = "end_dialog|ptht_p_" .. page.id .. "|Cancel|Apply|"
  return table.concat(d, "\n") .. "\n"
end

local function ApplyPage(page, f)
  for _, it in ipairs(page.items) do
    local kind, key = it[1], it[2]
    local v = f[key]
    if v ~= nil then
      if kind == "bool" then
        Cfg[key] = (v == "1")
      elseif kind == "int" then
        local n = tonumber(v)
        if n then Cfg[key] = math.max(0, math.floor(n)) end
      else
        Cfg[key] = tostring(v)
      end
    end
  end
  RefreshUI()                                -- samakan dengan window UI
  if page.id == "farm" and not Running and InWorld() and Cfg.PlantY > 0 then Order = BuildOrder() end
  Overlay("`2" .. page.label .. " applied")
end

-- Auto set dari posisi avatar sekarang
local function CapturePlantY()
  local px, py = MyPos()
  if not py then Overlay("`4Can't read position") return end
  local t = SafeTile(20, py)
  if t and t.fg ~= 0 and t.fg ~= Cfg.SeedID then py = py - 1 end
  Cfg.PlantY = py
  pcall(UI.Set, "f_PlantY", {value = tostring(py)})
  if not Running and InWorld() then Order = BuildOrder() end
  Overlay("`2PlantY: " .. py .. " (" .. #Order .. " tiles)")
  Say("`2PlantY di-set: " .. py)
end

local function CapturePoint()
  local x, y = MyPos()
  if not x then Overlay("`4Can't read position") return end
  Cfg.PointX, Cfg.PointY = x, y
  pcall(UI.Set, "f_PointX", {value = tostring(x)})
  pcall(UI.Set, "f_PointY", {value = tostring(y)})
  Overlay("`2CheckPoint: " .. x .. ", " .. y)
  Say("`2CheckPoint di-set: " .. x .. ", " .. y)
end

local function HandleDlg(ev)
  if ev.open == "main" then ShowDialog(MainDialog()) return end
  local name, btn, f = ev.name, ev.btn or "", ev.fields or {}
  if name == "ptht_main" then
    if btn == "btn_scan" then
      ShowDialog(ScanDialog())
    elseif btn == "btn_start" then
      if Running or StartRequested then Overlay("`9Script already running") else StartRequested = true end
    elseif btn == "btn_stop" then
      if Running then Running = false Say("`4Stop requested") end
    else
      for _, pg in ipairs(PAGES) do
        if pg.btn == btn then ShowDialog(PageDialog(pg)) return end
      end
    end
  elseif name == "ptht_scan" then
    if btn == "btn_refresh" then ShowDialog(ScanDialog()) else ShowDialog(MainDialog()) end
  else
    local id = name and name:match("^ptht_p_(.+)$")
    for _, pg in ipairs(PAGES) do
      if pg.id == id and pg.extra and btn == pg.extra[1] then
        if f[pg.items[1][2]] ~= nil then ApplyPage(pg, f) end   -- simpan dulu isian yang sudah diketik
        if btn == "btn_setplanty" then CapturePlantY() else CapturePoint() end
        ShowDialog(PageDialog(pg))                              -- tampilkan lagi dengan nilai baru
        return
      end
      if pg.id == id and f[pg.items[1][2]] ~= nil then   -- Apply: field terkirim
        ApplyPage(pg, f)
        ShowDialog(MainDialog())
        return
      end
    end
  end
end

local function PumpDialog()
  while #DlgQueue > 0 do
    local ev = table.remove(DlgQueue, 1)
    local ok, err = pcall(HandleDlg, ev)
    if not ok then
      if IsKilled(err) then error(err, 0) end
      Say("`4Dialog error: " .. tostring(err))
    end
  end
end

-- baca dialog_return milik script + perintah /ptht (paket tidak diteruskan ke server)
local function OnSend(a, b)
  local pkt = type(b) == "string" and b or (type(a) == "string" and a or "")
  if pkt == "" then return false end
  if pkt:find("action|input", 1, true) then
    local txt = pkt:match("text|([^\n]*)")
    if txt and txt:lower():gsub("%s+", "") == "/ptht" then
      if #DlgQueue < 20 then DlgQueue[#DlgQueue + 1] = {open = "main"} end
      return true
    end
  elseif pkt:find("action|dialog_return", 1, true) then
    local name = pkt:match("dialog_name|([^\n]*)")
    if name and name:sub(1, 5) == "ptht_" then
      local fields = {}
      for line in (pkt .. "\n"):gmatch("([^\n]*)\n") do
        local k, v = line:match("^([^|]+)|(.*)$")
        if k then fields[k] = v end
      end
      if #DlgQueue < 20 then
        DlgQueue[#DlgQueue + 1] = {name = name, btn = fields.buttonClicked, fields = fields}
      end
      return true
    end
  end
  return false
end

pcall(AddHook, "OnSendPacket", "ptht_send", function(a, b)
  local ok, r = pcall(OnSend, a, b)
  return ok and r == true
end)

-- ============================================================
-- Run
-- ============================================================
local function ApplyCfg()
  for _, k in ipairs({"SeedID", "MagBG", "PlantY", "StartCount", "TotalPTHT", "MissTree", "MissLimit",
                      "DelayEntering", "DelayHarvest", "DelayPlant", "DelayUWS", "MaxTPS", "StepDelay",
                      "EmptyStopSec", "PointX", "PointY", "DelayRespawn", "DelayAfterRespawn",
                      "VendingX", "VendingY", "DelayTake", "SpeedPauseSec", "SoftTimeoutSec", "StepTiles", "MoveTimeoutSec", "PlantRetry", "VerifyMs", "GapSweeps"}) do
    Cfg[k] = toint(Cfg[k])
  end
  Cfg.MissLimit = math.max(1, Cfg.MissLimit)
  Cfg.SoftTimeoutSec = math.max(5, Cfg.SoftTimeoutSec)
  Cfg.StepTiles = math.max(1, Cfg.StepTiles)
  Cfg.VerifyMs = math.max(200, Cfg.VerifyMs)
  Cfg.GapSweeps = math.max(1, Cfg.GapSweeps)
  Cfg.MoveTimeoutSec = math.max(3, Cfg.MoveTimeoutSec)
  Cfg.WebhookUrl = tostring(Cfg.WebhookUrl or "")
  Cfg.WebhookBrand = tostring(Cfg.WebhookBrand or "")
  Cfg.DiscordID = tostring(Cfg.DiscordID or ""):gsub("%D", "")
  if Cfg.DiscordID == "" then Cfg.DiscordID = "0" end
end

local function StartPTHT()
  local w = WorldInfo()
  if not w then Overlay("`4Join a world first") return end
  ApplyCfg()
  WorldName = w.name
  local ok, me = pcall(GetLocal)
  if ok and type(me) == "table" and me.name then
    local clean = me.name:gsub("`(%S)", "")
    Nick = clean:match("%S+") or "Unknown"
  end
  if Cfg.WebhookPTHT and type(MakeRequest) ~= "function" then
    Say("`4MakeRequest tidak tersedia, webhook dimatikan")
    Cfg.WebhookPTHT = false
    pcall(UI.Set, "c_WebhookPTHT", {value = false})
  end

  Running = true
  StartTime, PTHTStart, StartGems = os.time(), os.time(), GetGems()
  PTHT, SprayUWS = Cfg.StartCount, Cfg.StartCount
  Mag, Now, Missed = {}, 1, 0
  RemoteEmpty, MagEmpty, EmptyStreak, HarvestedAny = true, false, 0, false
  GhostActive, GhostHold = false, false
  SpeedHit, SpeedBusy, SoftNext, LastTile, StrictMove = false, false, false, nil, false
  CheatAt, NextTakeCheck, TakeCooldown = nil, 0, 0
  MagSwitch, MagDialog, MagWalkFail = false, nil, 0
  LastConsume = os.time()

  AddHook("OnVariant", "ptht_var", function(v)
    local okh, r = pcall(OnVariant, v)
    return okh and r == true
  end)

  Order = BuildOrder()
  Mag = ScanMag()
  Say(string.format("`2Farm tile: %d | magplant: %d | PlantY: %d", #Order, #Mag, Cfg.PlantY))
  if #Order == 0 then
    Say("`4Tidak ada tile farm. Cek PlantY / SeedID")
    Overlay("`40 farm tiles! Set PlantY & SeedID")
    Running = false
    return
  end

  local fx, fy = MyPos()
  if fx then Raw({state = FaceState(), x = fx * 32, y = fy * 32}) end   -- hadap arah tanam sejak awal
  if Cfg.ConsumeLucky then DoConsume() end
  if Cfg.AutoBuyCheats then
    BuyCheats()
    Sleep(2000)
  end
  EnsureNoGemDrop("awal", 2)                 -- Don't Drop Gems, dengan konfirmasi server
  Sleep(500)
  SyncGhost()
  PTHTGems = GetGems()                       -- setelah beli cheat, agar tidak terhitung rugi

  -- fase awal: seed yang sudah ada tidak dihancurkan
  if Count("ready") > 0 then Phase = "harvest"
  elseif Count("empty") > Cfg.MissTree / 10 then Phase = "plant"
  elseif Cfg.UseUWS then Phase = "harvest" else Phase = "plant" end
  Say("Fase awal: " .. Phase)
  WebhookText(Nick .. " PTHT dimulai di " .. WorldName .. " (" .. #Order .. " tile, " .. #Mag .. " magplant)")

  local emptyAt = nil
  while Running do
    if not InWorld() then
      Reenter()
    else
      SyncGhost()
      if CheatAt and now() >= CheatAt then
        CheatAt = nil
        SendCheatState(true)
      end
      if SpeedHit and Running then HandleSpeedHit() end
      if MagEmpty then NextMag() end
      if RemoteEmpty and Running then TakeRemote() end
      if EmptyStreak >= math.max(#Mag, 1) then
        emptyAt = emptyAt or now()
        if now() - emptyAt > Cfg.EmptyStopSec * 1000 then
          Say("`4Semua magplant kosong, berhenti")
          WebhookText("ALL Magplants Are Empty!")
          Running = false
        end
      else
        emptyAt = nil
      end
      if Running and not RemoteEmpty then
        AutoTakeConsumables()
        if Phase ~= "plant" then CheckConsume() end
        if Phase == "plant" then PlantPhase() else HarvestPhase() end
      end
    end
    PumpDialog()
    UpdateStatus()
    Sleep(50)
  end
end

local function Run()
  local ok, err = pcall(StartPTHT)
  if not ok and not IsKilled(err) then
    Say("`4Error: " .. tostring(err))
    pcall(WebhookText, Nick .. " PTHT error: " .. tostring(err))
  end
  local wasRunning = StartTime > 0
  Running = false
  pcall(Script.Off, "OnVariant", "ptht_var")
  Say("PTHT berhenti")
  if wasRunning then pcall(WebhookText, Nick .. " PTHT berhenti (" .. PTHT .. " PTHT, uptime " ..
    FTime(os.time() - StartTime) .. ")") end
  UpdateStatus()
end

Say("Ketik `2/ptht`` di chat untuk membuka menu dialog")

while true do
  if StartRequested then
    StartRequested = false
    if not Running then Run() end
  end
  if TestHook then
    TestHook = false
    ApplyCfg()
    if Cfg.WebhookUrl == "" then
      Overlay("`4Isi Webhook URL dulu")
    else
      local prev = Cfg.WebhookPTHT
      Cfg.WebhookPTHT = true
      SendWebhook(EmbedJSON(0))
      Cfg.WebhookPTHT = prev
      Overlay("`2Test webhook dikirim")
    end
  end
  PumpDialog()
  UpdateStatus()
  Sleep(250)
end
