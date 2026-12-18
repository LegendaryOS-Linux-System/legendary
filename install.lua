#!/usr/bin/env lua
-- Instalator `legendary` (Lua 5.1+ / 5.5, bez zewnętrznych bibliotek).
--   sudo ./install.lua              -> /usr: natywna binarka (zzc + gcc), a gdy ich brak — launcher uruchamiający `zsi`
--   ./install.lua --script          -> zawsze launcher + źródła w /usr/lib/legendary (wymaga zsi w PATH)
--   ./install.lua --native          -> zawsze natywna (wymaga zzc i gcc)
--   PREFIX=/usr/local ./install.lua ; DESTDIR=/tmp/rootfs ./install.lua   (obraz / pakiet)
--   ./install.lua --uninstall

local function die(msg, code)
  io.stderr:write(msg, "\n")
  os.exit(code or 1)
end

-- cytowanie argumentu dla sh
local function q(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

-- uruchamia polecenie; zwraca true/false
local function run(cmd)
  local ok = os.execute(cmd)
  -- Lua 5.1 zwraca liczbę, 5.2+ zwraca true|nil
  return ok == true or ok == 0
end

local function have(cmd)
  return run("command -v " .. q(cmd) .. " >/dev/null 2>&1")
end

local function mkdir_p(...)
  local parts = {}
  for _, d in ipairs({ ... }) do parts[#parts + 1] = q(d) end
  if not run("mkdir -p " .. table.concat(parts, " ")) then
    die("nie można utworzyć katalogów: " .. table.concat({ ... }, ", "))
  end
end

local function write_file(path, content, mode)
  local f, err = io.open(path, "wb")
  if not f then die("nie można zapisać " .. path .. ": " .. tostring(err)) end
  f:write(content)
  f:close()
  if mode and not run("chmod " .. mode .. " " .. q(path)) then
    die("chmod " .. mode .. " nie powiódł się: " .. path)
  end
end

-- katalog, w którym leży ten skrypt (bez zależności od cwd)
local function script_dir()
  local src = (arg and arg[0]) or "."
  local dir = src:match("^(.*)/[^/]*$")
  if dir == nil then dir = "." elseif dir == "" then dir = "/" end
  local p = io.popen("cd " .. q(dir) .. " 2>/dev/null && pwd")
  local abs = p and p:read("*l")
  if p then p:close() end
  if not abs or abs == "" then die("nie można ustalić katalogu skryptu: " .. dir) end
  return abs
end

local HERE   = script_dir()
local PREFIX = os.getenv("PREFIX");  if not PREFIX or PREFIX == "" then PREFIX = "/usr" end
local D      = os.getenv("DESTDIR") or ""
local BIN    = D .. PREFIX .. "/bin"
local LIB    = D .. PREFIX .. "/lib/legendary"
local COMP   = D .. PREFIX .. "/share/bash-completion/completions"
local ZCOMP  = D .. PREFIX .. "/share/zsh/site-functions"

-- argumenty
local mode = "auto"
for _, a in ipairs(arg or {}) do
  if a == "--script" then mode = "script"
  elseif a == "--native" then mode = "native"
  elseif a == "--uninstall" then mode = "uninstall"
  else
    io.stderr:write("nieznana opcja: ", a, "\n")
    os.exit(2)
  end
end

if mode == "uninstall" then
  run("rm -rf " .. q(LIB) .. " " .. q(BIN .. "/legendary") .. " "
      .. q(COMP .. "/legendary") .. " " .. q(ZCOMP .. "/_legendary"))
  print("usunięto legendary")
  os.exit(0)
end

if mode == "auto" then
  if have("zzc") and have("gcc") then mode = "native"
  elseif have("zsi") then mode = "script"
  else
    die("Potrzebny zzc+gcc (natywnie) albo zsi (launcher). Pobierz: https://github.com/Zenit-Linux/zsi/releases")
  end
end

mkdir_p(BIN, COMP, ZCOMP)

local runner  -- polecenie, którym uruchamiamy `legendary completion …`
if mode == "native" then
  if not (have("zzc") and have("gcc")) then die("tryb native wymaga zzc i gcc") end
  if not run("zzc " .. q(HERE .. "/src/main.zsharp") .. " -o " .. q(BIN .. "/legendary")) then
    die("kompilacja zzc nie powiodła się")
  end
  runner = q(BIN .. "/legendary")
else
  if not have("zsi") then die("tryb script wymaga zsi w PATH") end
  mkdir_p(LIB)
  -- kopiujemy wszystkie src/*.zsharp (glob rozwija sh)
  if not run("cp " .. q(HERE .. "/src") .. "/*.zsharp " .. q(LIB .. "/")
             .. " && chmod 0644 " .. q(LIB) .. "/*.zsharp") then
    die("nie można skopiować źródeł do " .. LIB)
  end
  -- launcher; ścieżka bez DESTDIR, bo to ścieżka w docelowym systemie
  write_file(BIN .. "/legendary",
    '#!/bin/sh\nexec zsi "' .. PREFIX .. '/lib/legendary/main.zsharp" "$@"\n', "0755")
  runner = "zsi " .. q(HERE .. "/src/main.zsharp")
end

-- uzupełnianie dla bash i zsh (LegendaryOS używa zsh)
if not run(runner .. " completion bash > " .. q(COMP .. "/legendary")) then
  die("nie udało się wygenerować uzupełniania bash")
end
if not run(runner .. " completion zsh > " .. q(ZCOMP .. "/_legendary")) then
  die("nie udało się wygenerować uzupełniania zsh")
end

print("zainstalowano (" .. mode .. "): " .. BIN .. "/legendary")
