#!/usr/bin/env lua
-- Testy legendary: uruchamiają narzędzie pod `zsi` z atrapami rpm-ostree/flatpak/KDE w PATH i sprawdzają
-- wyjście, kody wyjścia oraz dokładnie jakie polecenia zostałyby wykonane.
--   lua tests/run.lua [ścieżka-do-zsi]       interpreter (ZS_HOME wskazuje repo Z#, jeśli stdlib nie jest zainstalowane)
--   LEGENDARY_BIN=build/legendary lua tests/run.lua    ten sam zestaw na skompilowanej binarce (zzc)
-- Czysta biblioteka standardowa Lua (5.1+); jedyne zależności to sh i podstawowe narzędzia POSIX.

-- ------------------------------------------------------------------------ pomocnicze (powłoka / pliki)

local function q(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end

local function exitcode(a, _, c)
  if a == true then return 0 end
  if type(a) == "number" then return a > 255 and math.floor(a / 256) or a end   -- Lua 5.1
  return c or 1
end

local function sh(cmd) return exitcode(os.execute(cmd)) end

local function capture(cmd)
  local p = io.popen(cmd)
  local s = p:read("*a")
  p:close()
  return (s:gsub("\n+$", ""))
end

local function read(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end

local function write(path, content)
  local f = assert(io.open(path, "wb"))
  f:write(content)
  f:close()
end

local function append(path, content)
  local f = assert(io.open(path, "ab"))
  f:write(content)
  f:close()
end

local function exists(path)
  local f = io.open(path, "rb")
  if f then f:close() return true end
  return false
end

local function trim_nl(s) return s and (s:gsub("\n+$", "")) end
local function mkdir(...) local a = {} for _, d in ipairs({ ... }) do a[#a + 1] = q(d) end sh("mkdir -p " .. table.concat(a, " ")) end
local function chmod_x(path) sh("chmod +x " .. q(path)) end
local function copy(src, dst) sh("cp -r " .. q(src) .. " " .. q(dst)) end
local function rm_rf(path) sh("rm -rf " .. q(path)) end

local function plain(hay, needle) return hay:find(needle, 1, true) ~= nil end

-- ------------------------------------------------------------------------ minimalny parser JSON

local function json_decode(s)
  local i = 1
  local function ws() i = s:find("[^ \t\r\n]", i) or #s + 1 end
  local value
  local function str()
    local out = {}
    i = i + 1
    while true do
      local c = s:sub(i, i)
      if c == "" then error("niedomknięty napis JSON") end
      if c == '"' then i = i + 1 break end
      if c == "\\" then
        local e = s:sub(i + 1, i + 1)
        local map = { n = "\n", t = "\t", r = "\r", b = "\b", f = "\f", ["/"] = "/", ["\\"] = "\\", ['"'] = '"' }
        if e == "u" then
          local cp = tonumber(s:sub(i + 2, i + 5), 16) or 63
          out[#out + 1] = cp < 128 and string.char(cp) or "?"
          i = i + 6
        else
          out[#out + 1] = map[e] or e
          i = i + 2
        end
      else
        out[#out + 1] = c
        i = i + 1
      end
    end
    return table.concat(out)
  end
  function value()
    ws()
    local c = s:sub(i, i)
    if c == "{" then
      local t = {}
      i = i + 1; ws()
      if s:sub(i, i) == "}" then i = i + 1 return t end
      while true do
        ws()
        local k = str(); ws()
        assert(s:sub(i, i) == ":", "oczekiwano ':' w JSON")
        i = i + 1
        t[k] = value(); ws()
        local d = s:sub(i, i); i = i + 1
        if d == "}" then return t end
        assert(d == ",", "oczekiwano ',' w JSON")
      end
    elseif c == "[" then
      local t = {}
      i = i + 1; ws()
      if s:sub(i, i) == "]" then i = i + 1 return t end
      while true do
        t[#t + 1] = value(); ws()
        local d = s:sub(i, i); i = i + 1
        if d == "]" then return t end
        assert(d == ",", "oczekiwano ',' w JSON")
      end
    elseif c == '"' then
      return str()
    elseif s:sub(i, i + 3) == "true" then i = i + 4 return true
    elseif s:sub(i, i + 4) == "false" then i = i + 5 return false
    elseif s:sub(i, i + 3) == "null" then i = i + 4 return nil
    else
      local num = s:match("^-?%d+%.?%d*[eE]?[+-]?%d*", i)
      assert(num and #num > 0, "nieprawidłowy JSON na pozycji " .. i)
      i = i + #num
      return tonumber(num)
    end
  end
  local v = value()
  ws()
  assert(i > #s, "śmieci po JSON")
  return v
end

-- ------------------------------------------------------------------------ konfiguracja

local function script_dir()
  local src = arg and arg[0] or "."
  local dir = src:match("^(.*)/[^/]*$")
  if dir == nil then dir = "." elseif dir == "" then dir = "/" end
  return capture("cd " .. q(dir) .. " && pwd")
end

local HERE = script_dir()
local ROOT = HERE:match("^(.*)/[^/]*$") or "/"
local SRC = ROOT .. "/src/main.zsharp"
local FIX = HERE .. "/fixtures"

local CMD
local LEGENDARY_BIN = os.getenv("LEGENDARY_BIN")
if LEGENDARY_BIN and LEGENDARY_BIN ~= "" then
  CMD = { LEGENDARY_BIN }
else
  local zsi = (arg and arg[1]) or os.getenv("ZSI") or "zsi"
  if not zsi:find("/", 1, true) then            -- PATH bywa podmieniany w testach, więc rozwiązujemy z góry
    local found = capture("command -v " .. q(zsi) .. " 2>/dev/null")
    if found ~= "" then zsi = found end
  end
  CMD = { zsi, SRC }
end

local T = capture("mktemp -d")
local HOME = T .. "/home"
mkdir(T .. "/bin", HOME)
local FAKE_LOG = T .. "/calls.log"
write(FAKE_LOG, "")

-- zmienne środowiskowe przekazywane do każdego uruchomienia (odpowiednik `export` w bashu)
local ENV = {
  FAKE_LOG = FAKE_LOG,
  FAKE_STATUS = FIX .. "/status_pending.json",
  HOME = HOME,
  NO_COLOR = "1",
  LEGENDARY_LANG = "en",
}

-- atrapy poleceń systemowych
local fakes = { "rpm-ostree", "flatpak", "systemctl", "plasma-apply-lookandfeel", "plasma-apply-colorscheme",
  "plasma-apply-cursortheme", "plasma-apply-desktoptheme", "plasma-apply-wallpaperimage", "kwriteconfig6",
  "qdbus6", "wezterm" }
for _, n in ipairs(fakes) do
  write(T .. "/bin/" .. n, table.concat({
    "#!/bin/sh",
    'echo "' .. n .. ' $*" >> "$FAKE_LOG"',
    'if [ "' .. n .. '" = rpm-ostree ] && [ "$1" = status ]; then cat "$FAKE_STATUS"; exit 0; fi',
    'if [ "' .. n .. '" = flatpak ] && [ "$1" = remotes ]; then echo "flathub  system"; exit 0; fi',
    "exit ${FAKE_RC:-0}",
    "",
  }, "\n"))
  chmod_x(T .. "/bin/" .. n)
end
write(T .. "/bin/fc-list", '#!/bin/sh\necho "Pixelify Sans:style=Regular"\n')
chmod_x(T .. "/bin/fc-list")

-- ------------------------------------------------------------------------ uruchamianie i asercje

local PASS, FAILN = 0, 0
local OUT, RC = "", 0

-- run(args, {env = {K=V}, input = "tekst", path = "…"}) ustawia globalne OUT (bez końcowych \n) i RC
local function run(args, opts)
  opts = opts or {}
  write(FAKE_LOG, "")
  local merged = {}
  for k, v in pairs(ENV) do merged[k] = v end
  for k, v in pairs(opts.env or {}) do merged[k] = v end
  merged.PATH = opts.path or (T .. "/bin:" .. (os.getenv("PATH") or "/usr/bin:/bin"))
  local keys = {}
  for k in pairs(merged) do keys[#keys + 1] = k end
  table.sort(keys)
  local parts = { "env" }
  for _, k in ipairs(keys) do parts[#parts + 1] = q(k .. "=" .. merged[k]) end
  for _, w in ipairs(CMD) do parts[#parts + 1] = q(w) end
  for _, a in ipairs(args) do parts[#parts + 1] = q(a) end
  local stdin = "/dev/null"
  if opts.input then stdin = T .. "/stdin"; write(stdin, opts.input) end
  local outfile = T .. "/out.txt"
  RC = sh(table.concat(parts, " ") .. " > " .. q(outfile) .. " 2>&1 < " .. q(stdin))
  OUT = trim_nl(read(outfile) or "")
end

-- skrót: split("login auto -y") -> {"login","auto","-y"}; argumenty ze spacjami podawaj jako tabelę
local function A(s)
  local t = {}
  for w in s:gmatch("%S+") do t[#t + 1] = w end
  return t
end

local function ok(name) PASS = PASS + 1; print("  ok   " .. name) end
local function bad(name, detail)
  FAILN = FAILN + 1
  print("  FAIL " .. name)
  if detail and detail ~= "" then print("       " .. detail) end
end
local function check(cond, name, detail) if cond then ok(name) else bad(name, detail) end end

local function rc(code, name)
  check(RC == code, name .. " (kod " .. code .. ")", ("oczekiwano kodu %d, jest %d; wyjście: %s"):format(code, RC, OUT:sub(1, 300)))
end
local function has(s, name) check(plain(OUT, s), name, "brak '" .. s .. "' w wyjściu: " .. OUT:sub(1, 300)) end
local function hasnt(s, name) check(not plain(OUT, s), name, "nie powinno być '" .. s .. "'") end

local function log_lines()
  local t = {}
  for l in (read(FAKE_LOG) or ""):gmatch("[^\n]+") do t[#t + 1] = l end
  return t
end
local function called(cmd, name)
  local found = false
  for _, l in ipairs(log_lines()) do if l == cmd then found = true break end end
  check(found, name, "brak wywołania '" .. cmd .. "'; log: " .. table.concat(log_lines(), ";"))
end
local function notcalled(cmd, name)
  check(not plain(read(FAKE_LOG) or "", cmd), name, "nie powinno być wywołania '" .. cmd .. "'")
end

-- sprawdza strukturę JSON z OUT: pred(d) ma zwrócić true
local function json_is(name, pred)
  local okp, d = pcall(json_decode, OUT)
  local good = false
  if okp then
    local okc, res = pcall(pred, d)
    good = okc and res and true or false
  end
  check(good, name, OUT:sub(1, 200))
end

local function section(title) print(); print("== " .. title) end

-- ------------------------------------------------------------------------ testy

local function tests()
  section("podstawy")
  run({ "--version" });                    rc(0, "--version");                 has("legendary 0.2.0", "numer wersji")
  run({ "help" });                         rc(0, "help");                      has("Commands", "lista poleceń")
  run(A("--bogus status"));                rc(2, "nieznana opcja");            has("nieznana opcja", "komunikat o opcji")
  run({ "frobnicate" });                   rc(2, "nieznane polecenie");        has("Unknown command", "komunikat o poleceniu")
  run({ "help" }, { env = { LEGENDARY_LANG = "pl" } }); has("Polecenia", "język polski z LEGENDARY_LANG")
  run(A("--lang pl help"));                has("Użycie", "--lang pl")

  section("status")
  run({ "status" });                       rc(0, "status"); has("for-desktops", "edycja"); has("classic", "branch"); has("42.20261215.0", "wersja uruchomiona")
  has("42.20261216.0", "wersja oczekująca"); has("42.20261201.0", "wersja poprzednia"); has("waiting for a reboot", "ostrzeżenie o restarcie")
  run(A("status --json"));                 rc(0, "status --json")
  json_is("JSON poprawny i kompletny", function(d) return d.edition == "for-desktops" and d.reboot_required == true and d.layered == 2 end)
  run({ "status" }, { env = { FAKE_STATUS = FIX .. "/status_clean.json" } }); has("for-servers", "edycja serwerowa"); hasnt("waiting for a reboot", "brak ostrzeżenia bez oczekującego")

  section("update")
  run(A("update --dry-run"));              rc(0, "update --dry-run"); has("rpm-ostree upgrade", "pokazuje upgrade"); has("flatpak update -y", "pokazuje flatpak")
  check(#(read(FAKE_LOG) or "") == 0, "dry-run niczego nie wykonał", read(FAKE_LOG))
  run({ "update" });                       rc(0, "update"); called("rpm-ostree upgrade", "wykonano upgrade"); called("flatpak update -y --noninteractive", "wykonano flatpak update")
  has("will apply after a reboot", "informacja o restarcie")
  run(A("update --check"));                rc(0, "update --check"); called("rpm-ostree upgrade --check", "tylko sprawdzanie"); notcalled("flatpak update", "bez flatpak przy --check")
  run(A("update --system --reboot"));      called("rpm-ostree upgrade --reboot", "--reboot przekazane"); notcalled("flatpak update", "--system pomija flatpak")
  run(A("update --apps"));                 called("flatpak update -y --noninteractive", "--apps robi flatpak"); notcalled("rpm-ostree upgrade", "--apps pomija system")
  run(A("update --no-flatpak"));           notcalled("flatpak update", "--no-flatpak")
  run(A("update --system"), { env = { FAKE_RC = "1" } }); rc(1, "porażka upgrade propaguje kod"); has("System update failed", "komunikat o porażce")
  run(A("update --system"), { env = { FAKE_STATUS = FIX .. "/status_clean.json" } }); has("up to date", "system aktualny")

  section("rollback")
  run(A("rollback -y"));                   rc(0, "rollback -y"); called("rpm-ostree rollback", "wykonano rollback"); has("42.20261201.0", "pokazuje wersję docelową")
  run({ "rollback" }, { input = "n\n" });  rc(0, "rollback odmowa"); notcalled("rpm-ostree rollback", "po 'n' nic nie robi"); has("Cancelled", "komunikat anulowania")
  run({ "rollback" }, { input = "t\n" });  called("rpm-ostree rollback", "po 't' wykonuje")
  run({ "rollback" }, { input = "" });     notcalled("rpm-ostree rollback", "EOF na stdin = nie")
  run(A("rollback -y"), { env = { FAKE_STATUS = FIX .. "/status_single.json" } }); rc(1, "brak poprzedniego wdrożenia"); has("no previous deployment", "komunikat"); notcalled("rollback", "nic nie wykonano")

  section("pkg")
  run(A("pkg install htop btop"));         rc(0, "pkg install"); called("rpm-ostree install --idempotent htop btop", "polecenie install")
  run(A("pkg remove htop"));               called("rpm-ostree uninstall htop", "pkg remove")
  run(A("pkg install -- -rf"));            rc(2, "odrzuca opcję jako nazwę"); notcalled("install", "nic nie wykonano")
  run({ "pkg", "install", "a;b" });        rc(2, "odrzuca znaki specjalne")
  run(A("pkg install"));                   rc(2, "wymaga nazw")
  run(A("pkg list"));                      rc(0, "pkg list"); has("htop", "lista pakietów"); has("neovim", "drugi pakiet")
  run(A("pkg list --json"));               json_is("pkg list --json", function(d) return #d == 2 and d[1] == "htop" and d[2] == "neovim" end)
  run(A("pkg reset -y"));                  called("rpm-ostree reset", "pkg reset")

  section("app")
  run(A("app install org.mozilla.firefox")); rc(0, "app install"); called("flatpak install -y --noninteractive flathub org.mozilla.firefox", "polecenie flatpak install")
  run(A("app remove org.mozilla.firefox"));  called("flatpak uninstall -y --noninteractive org.mozilla.firefox", "app remove")
  run({ "app", "install", "x y" });          rc(2, "odrzuca zły ID")
  run(A("app search kde photo"));            called("flatpak search kde photo", "app search łączy frazę")
  run(A("app list"));                        called("flatpak list --app --columns=application,name,version", "app list")

  section("edition")
  run(A("edition show"));                    has("for-desktops", "edition show")
  run(A("edition list"));                    has("blue-environment", "edition list")
  run(A("edition switch for-desktops blue -y")); rc(0, "edition switch")
  called("rpm-ostree rebase ostree-unverified-registry:ghcr.io/legendaryos-linux-system/legendaryos-for-desktops:blue-environment", "rebase z aliasem blue")
  run(A("edition switch for-servers classic -y"), { env = { LEGENDARY_REGISTRY = "registry.example/leg" } })
  called("rpm-ostree rebase ostree-unverified-registry:registry.example/leg/legendaryos-for-servers:classic", "LEGENDARY_REGISTRY")
  run(A("edition switch for-phones classic -y")); rc(2, "for-phones odrzucone")
  run(A("edition switch for-servers blue -y"));   rc(2, "serwer nie ma blue-environment")
  run(A("edition switch for-desktops x -y"));     rc(2, "zły branch")
  run(A("edition switch"));                       rc(2, "brak argumentów")

  section("pxde / terminal / clean")
  run(A("pxde status"));                   rc(1, "pxde status bez instalacji"); has("missing", "wykrywa braki")
  mkdir(HOME .. "/.local/share/plasma/look-and-feel/org.legendaryos.pxde", HOME .. "/.local/share/wallpapers/PxDE-Nebula/contents/images")
  run(A("pxde status"));                   has("org.legendaryos.pxde", "wykrywa zainstalowany Look-and-Feel")
  run(A("pxde apply"));                    rc(0, "pxde apply"); called("plasma-apply-lookandfeel -a org.legendaryos.pxde", "look-and-feel")
  called("plasma-apply-colorscheme PxDE", "kolory"); called("plasma-apply-cursortheme PxDE-Cursors", "kursor")
  called("kwriteconfig6 --file kwinrc --group TabBox --key LayoutName pxde", "Alt+Tab"); called("qdbus6 org.kde.KWin /KWin reconfigure", "reconfigure KWin")
  run(A("pxde reset -y"));                 called("plasma-apply-lookandfeel -a org.kde.breezedark.desktop", "pxde reset")
  run(A("pxde wallpaper bogus"));          rc(2, "zła tapeta")
  run(A("terminal status"));               rc(0, "terminal status"); has("WezTerm", "pokazuje WezTerm")
  local SYS = T .. "/etc-wezterm"
  mkdir(SYS .. "/legendary")
  write(SYS .. "/wezterm.lua", "return {}\n"); write(SYS .. "/legendary/colors.lua", "x\n")
  ENV.LEGENDARY_WEZTERM_SYSTEM = SYS
  run(A("terminal reset -y --dry-run"));   rc(0, "terminal reset --dry-run")
  check(not exists(HOME .. "/.config/wezterm"), "dry-run niczego nie skopiował")
  mkdir(HOME .. "/.config/wezterm"); write(HOME .. "/.config/wezterm/wezterm.lua", "stara\n")
  run(A("terminal reset -y"));             rc(0, "terminal reset")
  check(trim_nl(read(HOME .. "/.config/wezterm.bak/wezterm.lua")) == "stara", "stara konfiguracja w .bak")
  check(trim_nl(read(HOME .. "/.config/wezterm/wezterm.lua")) == "return {}" and exists(HOME .. "/.config/wezterm/legendary/colors.lua"),
        "skopiowano konfigurację rekursywnie")
  run(A("terminal reset -y"));             rc(0, "terminal reset drugi raz (nadpisuje .bak)")
  ENV.LEGENDARY_WEZTERM_SYSTEM = nil
  run(A("terminal reset -y"), { env = { LEGENDARY_WEZTERM_SYSTEM = "/nonexistent" } }); rc(1, "brak konfiguracji systemowej")
  run({ "clean" });                        rc(0, "clean"); called("rpm-ostree cleanup -bm", "cleanup"); called("flatpak uninstall --unused -y --noninteractive", "flatpak unused")

  section("login (SDDM: hasło czy autologowanie)")
  local LR = T .. "/root"
  ENV.LEGENDARY_ROOT = LR
  mkdir(LR .. "/etc", LR .. "/usr/share/sddm")
  write(LR .. "/etc/passwd", "root:x:0:0::/root:/bin/bash\nania:x:1000:1000::/home/ania:/usr/bin/zsh\nsvc:x:1001:1001::/:/usr/sbin/nologin\n")
  local CONF = LR .. "/etc/sddm.conf.d/20-legendaryos-autologin.conf"
  local DONE = LR .. "/var/lib/legendaryos/autologin.done"
  run({ "login" });                        rc(0, "login status");            has("asks for a password", "domyślnie hasło")
  run(A("login auto --dry-run -y"));       rc(0, "login auto --dry-run");    check(not exists(CONF), "dry-run nie zapisał konfiguracji")
  run(A("login auto"), { input = "n\n" }); rc(0, "login auto: odmowa");      has("Cancelled", "anulowano"); check(not exists(CONF), "po 'n' nic nie zapisano")
  run(A("login auto -y"));                 rc(0, "login auto (pierwsze zwykłe konto)"); has("ania", "wybrano konto ania")
  local conf = "\n" .. (read(CONF) or "")
  check(plain(conf, "\nUser=ania\n") and plain(conf, "\n[Autologin]\n") and plain(conf, "\nSession=plasma\n"),
        "plik autologinu poprawny", conf)
  check(exists(DONE), "znacznik autologin.done (usługa z instalatora nie nadpisze wyboru)")
  run(A("login status"));                  has("autologin", "status: autologin"); has("ania", "status: konto")
  run(A("login status --json"));           json_is("login status --json", function(d) return d.mode == "auto" and d.user == "ania" and d.sddm == true end)
  run(A("login auto svc -y"));             rc(2, "odrzuca konto bez powłoki"); run(A("login auto root -y")); rc(2, "odrzuca roota")
  run({ "login", "auto", "a;b", "-y" });   rc(2, "odrzuca złą nazwę")
  write(CONF, "[Autologin]\nUser=ania\n"); mkdir(LR .. "/etc/sddm.conf.d")
  run(A("login ask"));                     rc(0, "login ask");               check(not exists(CONF), "usunięto autologin")
  run(A("login status"));                  has("asks for a password", "status po ask")
  write(LR .. "/etc/sddm.conf.d/50-inny.conf", "[Autologin]\nUser=zed\n")
  run(A("login ask"));                     rc(1, "ask: autologin z innego pliku"); has("50-inny.conf", "wskazuje cudzy plik")
  rm_rf(LR .. "/etc/sddm.conf.d/50-inny.conf")
  rm_rf(LR .. "/usr/share/sddm")
  run(A("login status"));                  rc(1, "login status bez SDDM");   has("no SDDM", "edycja bez SDDM")
  run(A("login auto -y"));                 rc(1, "login auto bez SDDM")
  run(A("login bogus"));                   rc(2, "nieznane polecenie login")

  section("tools (narzędzia HackerOS)")
  mkdir(LR .. "/usr/share/HackerOS", LR .. "/usr/libexec/legendaryos", LR .. "/usr/bin")
  local IMG = LR .. "/usr/share/HackerOS/hackeros-tools.squashfs"
  run({ "tools" });                        rc(1, "tools bez obrazu");        has("Image missing", "brak obrazu")
  write(LR .. "/etc/os-release", "ID=legendaryos\nLEGENDARYOS_EDITION=for-phones\n")
  run({ "tools" });                        rc(0, "tools na telefonie");      has("for-phones", "telefon nie ma narzędzi")
  write(LR .. "/etc/os-release", "ID=legendaryos\nLEGENDARYOS_EDITION=for-desktops\n")
  write(IMG, "obraz")
  write(T .. "/bin/unsquashfs", '#!/bin/sh\nif [ "$1" = "-cat" ]; then echo "$FAKE_VERSIONS"; exit 0; fi\nexit 1\n'); chmod_x(T .. "/bin/unsquashfs")
  ENV.FAKE_VERSIONS = "hsharp v1.0 v1.0\nbit v0.5 v0.5\nhco 2.0.0 latest"
  write(LR .. "/usr/bin/bit", "#!/bin/sh\n"); write(LR .. "/usr/bin/h#", "#!/bin/sh\n")
  run({ "tools" });                        rc(0, "tools status");            has("hsharp", "lista: hsharp"); has("v1.0", "wersja h#"); has("/usr/bin/bit", "wrapper bit"); has("no wrapper", "brak wrappera hco")
  has("latest", "wydanie hco (latest)")
  run(A("tools list"));                    rc(0, "tools list");              has("bit v0.5", "bit z wersją")
  run(A("tools --json"))
  json_is("tools --json", function(d)
    if not d.present or #d.tools ~= 3 then return false end
    return d.tools[1].name == "hsharp" and d.tools[2].name == "bit" and d.tools[3].name == "hco"
  end)
  run(A("tools path"));                    has("hackeros-tools.squashfs", "tools path")
  local SUM = capture("sha256sum " .. q(IMG) .. " | cut -c1-16")
  write(LR .. "/usr/libexec/legendaryos/hackeros-tools.id", SUM .. "\n")
  run(A("tools verify"));                  rc(0, "tools verify: zgodny");    has("intact", "obraz nienaruszony")
  append(IMG, "zepsute\n")
  run(A("tools verify"));                  rc(1, "tools verify: uszkodzony"); has("differs", "wykrywa różnicę")
  run(A("tools mount --dry-run"));         rc(0, "tools mount --dry-run");   has("systemctl start run-hackeros-tools.mount", "polecenie mount")
  run(A("tools umount"));                  rc(0, "tools umount");            called("systemctl stop run-hackeros-tools.mount", "wykonano umount")
  run(A("tools run -n -- bit --version")); has("hackeros-tool bit --version", "run przekazuje argumenty po --")
  run({ "tools", "run", "a;b" });          rc(2, "run odrzuca złą nazwę");   run(A("tools run")); rc(2, "run wymaga nazwy")
  run({ "doctor" });                       has("HackerOS tools", "doctor: narzędzia HackerOS"); has("image corrupted", "doctor: wykrywa uszkodzony obraz")
  write(LR .. "/etc/os-release", "ID=legendaryos\nLEGENDARYOS_EDITION=for-phones\n"); rm_rf(IMG)
  run({ "doctor" });                       hasnt("HackerOS tools", "doctor pomija narzędzia na telefonie")
  ENV.FAKE_VERSIONS = nil

  section("shell (zsh / p10k)")
  mkdir(LR .. "/etc/skel/.oh-my-zsh/custom/themes/powerlevel10k"); write(LR .. "/etc/skel/.oh-my-zsh/oh-my-zsh.sh", "")
  write(LR .. "/etc/skel/.zshrc", "source $ZSH/oh-my-zsh.sh\nsource ~/.p10k.zsh\n"); write(LR .. "/etc/skel/.p10k.zsh", "# p10k\n")
  copy(LR .. "/etc/skel/.zshrc", HOME .. "/.zshrc"); copy(HOME .. "/.zshrc", HOME .. "/.p10k.zsh")
  run({ "shell" });                        rc(1, "shell status: zapętlone .p10k.zsh"); has("sources itself", "wykrywa samowczytywanie"); has("Oh My Zsh", "wykrywa brak Oh My Zsh")
  run(A("shell repair -y --dry-run"));     rc(0, "shell repair --dry-run");  check(read(HOME .. "/.p10k.zsh") == read(HOME .. "/.zshrc"), "dry-run niczego nie zmienił")
  run(A("shell repair -y"));               rc(0, "shell repair")
  check(trim_nl(read(HOME .. "/.p10k.zsh")) == "# p10k" and exists(HOME .. "/.p10k.zsh.bak"), ".p10k.zsh przywrócony, stary w .bak")
  check(exists(HOME .. "/.oh-my-zsh/oh-my-zsh.sh"), "Oh My Zsh skopiowany z /etc/skel")
  run({ "shell" });                        rc(0, "shell status po naprawie")
  run(A("shell repair -y"));               has("nothing to repair", "drugi repair nic nie robi")
  run(A("shell repair"), { input = "n\n" }); rc(0, "shell repair: odmowa")
  run(A("shell bogus"));                   rc(2, "nieznane polecenie shell")

  section("pxde default")
  run(A("pxde default"));                  rc(1, "pxde default: brak motywu systemowego"); has("not PxDE", "ostrzega")
  mkdir(LR .. "/etc/xdg"); write(LR .. "/etc/xdg/kdeglobals", "[KDE]\nLookAndFeelPackage=org.legendaryos.pxde\n")
  run(A("pxde default"));                  has("org.legendaryos.pxde", "pokazuje motyw systemowy")
  run(A("pxde apply --layout -n"));        has("plasma-apply-lookandfeel -a org.legendaryos.pxde --resetLayout", "--layout dodaje --resetLayout")
  run(A("pxde apply -n"));                 hasnt("resetLayout", "bez --layout nie resetuje panelu")
  ENV.LEGENDARY_ROOT = nil

  section("doctor / completion")
  run({ "doctor" });                       rc(0, "doctor z atrapami"); has("rpm-ostree", "sprawdza rpm-ostree"); has("Pixelify Sans", "wykrywa czcionki"); has("flathub", "wykrywa flathub")
  run({ "doctor" }, { path = "/usr/bin:/bin" }); rc(1, "doctor bez rpm-ostree"); has("unavailable", "zgłasza brak rpm-ostree")
  run(A("completion bash"));               has("complete -F _legendary legendary", "completion bash"); has("login) COMPREPLY", "completion: login"); has("tools|hackeros)", "completion: tools")
  write(T .. "/comp.bash", OUT .. "\n")
  check(sh("bash -n " .. q(T .. "/comp.bash")) == 0, "skrypt uzupełniania to poprawny bash")
  run(A("completion zsh"));                rc(0, "completion zsh"); has("#compdef legendary", "nagłówek compdef"); has("login) _values", "zsh: login")
  if sh("command -v zsh >/dev/null 2>&1") == 0 then
    write(T .. "/comp.zsh", OUT .. "\n")
    check(sh("zsh -n " .. q(T .. "/comp.zsh")) == 0, "skrypt uzupełniania to poprawny zsh")
  end
  run(A("completion fish"));               rc(2, "completion: nieobsługiwana powłoka")
end

local okrun, err = pcall(tests)
rm_rf(T)
if not okrun then
  io.stderr:write("\nBŁĄD w teście: ", tostring(err), "\n")
  os.exit(2)
end

print()
print(("wynik: %d ok, %d błędów"):format(PASS, FAILN))
os.exit(FAILN == 0 and 0 or 1)
