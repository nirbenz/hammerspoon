-- Open the hs.ipc message port so the `hs` CLI can reach this instance
-- (needed for `hs -c "..."`, e.g. scripted reloads).
require("hs.ipc")

-----------------------------------------------
-- Rectangle/Spectacle via Lunette
-----------------------------------------------
-- Window bindings now live in the KEYMAP table at the bottom of this
-- file (single source of truth) and are generated via keymap.toLunette.
-- The spoon is loaded here; bindHotkeys is called after KEYMAP is defined.

hs.loadSpoon("Lunette")
repeatResize = true -- Lunette global: repeated presses cycle 1/2 -> 2/3 -> 1/3

-----------------------------------------------
-- NEW ALT TAB
-----------------------------------------------
-- https://apple.stackexchange.com/questions/402787/reuse-cmdtab-for-hammerspoon-application-switcher

-- switcher = hs.window.switcher.new(hs.window.filter.new():setCurrentSpace(true))
hs.window.filter.forceRefreshOnSpaceChange = true
local wf = hs.window.filter
-- Standard windows only: the default roles also admit dialogs, and macOS 27's
-- MenuBarAgent plus menu bar tools (Thaw) own untitled, unsnapshottable
-- dialog windows that showed up as dead tiles. The override beats per-app filters.
local altTabFilter = wf.new()
  :setOverrideFilter{ currentSpace = true, allowRoles = "AXStandardWindow" }
  :allowApp("System Settings")

altTabFilter:setAppFilter("Messages", {}) -- allow all windows (incl invisible) if Messenger is flaky
altTabFilter:setSortOrder(wf.sortByFocusedLast)

local switcher = hs.window.switcher.new(altTabFilter)

-- switcher.ui.highlightColor = {0.4,0.4,0.5,0.8} -- gray
switcher.ui.highlightColor = {1.0, 0.64, 0.11, 0.3} -- brighter orange
-- switcher.ui.backgroundColor = {0.3, 0.3, 0.3, 0.5} -- gray
switcher.ui.backgroundColor = {1.0, 0.64, 0.0, 0.3} -- orange
switcher.ui.fontName = 'Menlo'
switcher.ui.textSize = 14
switcher.ui.showTitles = true
switcher.ui.thumbnailSize = 200
switcher.ui.selectedThumbnailSize = 200
switcher.ui.showSelectedThumbnail = false
switcher.ui.showSelectedTitle = false
switcher.ui.showThumbnails = true
switcher.ui.animationDuration = 0

local tabKey = hs.keycodes.map["tab"]

local secureInputApps = {"1Password 7", "1Password", "SecurityAgent", "UserNotificationCenter", "Keychain Access"}

local function mapCmdTab(e)
  if hs.eventtap.isSecureInputEnabled() then
    for _, name in ipairs(secureInputApps) do
      local app = hs.application.get(name)
      if app then
        app:activate()
        hs.alert.show(name .. " is waiting for input", 1.5)
        return false
      end
    end
    hs.alert.show("A password prompt is blocking the switcher", 1.5)
    return false
  end

  local flags = e:getFlags()
  local key = e:getKeyCode()

  if key == tabKey and flags:containExactly{"cmd"} then
    switcher:next()
    return true
  elseif key == tabKey and flags:containExactly{"cmd","shift"} then
    switcher:previous()
    return true
  end

  return false
end

tapCmdTab = hs.eventtap.new({hs.eventtap.event.types.keyDown}, mapCmdTab)
tapCmdTab:start()

-----------------------------------------------
-- WINDOWS AND SPACES
-----------------------------------------------

-- uses with: https://github.com/asmagill/hs._asm.spaces
-- and code from: https://github.com/Hammerspoon/hammerspoon/issues/3111
local hotkey = require "hs.hotkey"
local window = require "hs.window"
local spaces = require "hs.spaces"

-- Enable Spotlight support for better application name matching
hs.application.enableSpotlightForNameSearches(true)


function getGoodFocusedWindow(nofull)
   local win = window.focusedWindow()
   if not win then return end
   
   -- Add app identification info
   local app = win:application()
   if app then
      print(string.format("Application: %s (Bundle ID: %s)", 
                         app:name() or "unknown", 
                         app:bundleID() or "unknown"))
   end
   
   if not win:isStandard() then return end
   if nofull and win:isFullScreen() then return end
   return win
end 

function flashScreen(screen)
   local flash=hs.canvas.new(screen:fullFrame()):appendElements({
    action = "fill",
    fillColor = { alpha = 0.25, red=1},
    type = "rectangle"})
   flash:show()
   hs.timer.doAfter(.15,function () flash:delete() end)
end 

function switchSpace(skip,dir)
   for i=1,skip do
      hs.eventtap.keyStroke({"ctrl","fn"},dir,0) -- "fn" is a bugfix!
   end
end

local hse, hsee, hst = hs.eventtap,hs.eventtap.event,hs.timer

--- This stopped working since Sequoia
function moveWindowOneSpacePreSequoia(dir,switch)
   local win = getGoodFocusedWindow(true)
   if not win then return end
   local screen=win:screen()
   local uuid=screen:getUUID()
   local userSpaces=nil
   for k,v in pairs(spaces.allSpaces()) do
      userSpaces=v
      if k==uuid then break end
   end
   if not userSpaces then return end
   local thisSpace=spaces.windowSpaces(win) -- first space win appears on
   if not thisSpace then
      print("Could not determine window's space")
        return 
    else
        print(string.format("Current space: %s", thisSpace))
        thisSpace=thisSpace[1]
    end

   local last=nil
   local skipSpaces=0
   for _, spc in ipairs(userSpaces) do
      if spaces.spaceType(spc)~="user" then -- skippable space
    skipSpaces=skipSpaces+1
      else
    if last and
       ((dir=="left" and spc==thisSpace) or
        (dir=="right" and last==thisSpace)) then
          local newSpace=(dir=="left" and last or spc)
             print("Attempting to move window to space: " .. newSpace)
          if switch then
            -- spaces.gotoSpace(newSpace)  -- also possible, invokes MC
            switchSpace(skipSpaces+1,dir)
          end
            print(win, newSpace)
            win:focus()  -- Focus the window
            win:raise()    -- Bring to front
            spaces.moveWindowToSpace(win,newSpace)
            -- Silica:focusedWindowToSpace(newSpace)
            -- Drag:focusedWindowToSpace(newSpace)
            win:focus()  -- Focus the window
            win:raise()    -- Bring to front
          return
    end
    last=spc    -- Haven't found it yet...
    skipSpaces=0
      end
   end
   flashScreen(screen)   -- Shouldn't get here, so no space found
end


--- Move a window to another space on its screen by holding its title bar
--- while switching space with ctrl+arrow. Replaces Drag.spoon, whose
--- Mission Control drag broke on macOS 27: Mission Control ignores
--- synthetic mouse events (Hammerspoon#3897, trick from #3698).
--- Does not carry iTerm2 windows; a real title bar drag there works.
local TITLEBAR_GRAB_Y = 14  -- px below the window top: mid title bar, clear of the resize edge

local function modifiersHeld()
    local m = hs.eventtap.checkKeyboardModifiers()
    return m.cmd or m.alt or m.ctrl or m.shift or m.fn
end

local function carryWindow(win, steps, dir, after)
    local types = hs.eventtap.event.types
    local function carry()
        local f = win:frame()
        local grab = { x = f.x + f.w / 2, y = f.y + TITLEBAR_GRAB_Y }
        local mouseBack = hs.mouse.absolutePosition()
        win:focus()
        hs.mouse.absolutePosition(grab)
        hs.eventtap.event.newMouseEvent(types.leftMouseDown, grab):post()
        -- Apps that drag their own title bar (Telegram) only start on movement;
        -- out and back leaves the window where it was
        hs.eventtap.event.newMouseEvent(types.leftMouseDragged, { x = grab.x + 8, y = grab.y }):post()
        hs.eventtap.event.newMouseEvent(types.leftMouseDragged, grab):post()
        hs.timer.doAfter(0.15, function()
            switchSpace(1, dir)
            hs.timer.doAfter(0.4, function()
                hs.eventtap.event.newMouseEvent(types.leftMouseUp, hs.mouse.absolutePosition()):post()
                hs.mouse.absolutePosition(mouseBack)
                win:focus()
                -- One space per grab: a single hold across several switches drops the window
                if steps > 1 then
                    carryWindow(win, steps - 1, dir, after)
                elseif after then
                    after()
                end
            end)
        end)
    end
    -- The hotkey's modifiers, still held, stop the title bar grab from carrying the window
    hs.timer.waitUntil(function() return not modifiersHeld() end, carry, 0.02)
end

function moveWindowOneSpace(dir)
    local win = getGoodFocusedWindow(true)
    if not win then return end
    local screen = win:screen()
    local allSpaces = spaces.spacesForScreen(screen)
    local i = hs.fnutils.indexOf(allSpaces, spaces.activeSpaceOnScreen(screen))
    if not allSpaces[(dir == "right") and i + 1 or i - 1] then
        flashScreen(screen)  -- no space in this direction
        return
    end
    carryWindow(win, 1, dir)
end

-----------------------------------------------
-- NEW SPACE AND MOVE WINDOW
-----------------------------------------------

local function axChild(el, id)
    for _, e in ipairs(el) do
        if e.AXIdentifier == id then return e end
    end
end

local function waitFor(fn, timeout)
    local deadline = hs.timer.secondsSinceEpoch() + timeout
    repeat
        local v = fn()
        if v then return v end
        hs.timer.usleep(50000)
    until hs.timer.secondsSinceEpoch() > deadline
end

--- hs.spaces.addSpaceToScreen looks for Mission Control in the Dock, which
--- macOS 27 moved to WindowManager (Hammerspoon#3897). Press its "+" there.
--- Displays are matched by frame: mc.display's AXDisplayID is not screen:id().
local function addSpaceToScreen(screen)
    local wm = hs.axuielement.applicationElement(
        hs.application.applicationsForBundleID("com.apple.WindowManager")[1])
    wm:setTimeout(1)
    local full = screen:fullFrame()
    local function addButton()
        for _, d in ipairs(wm) do
            local f = d.AXIdentifier == "mc.display" and d.AXFrame
            if f and f.x == full.x and f.y == full.y then
                local mcSpaces = axChild(d, "mc.spaces")
                return mcSpaces and axChild(mcSpaces, "mc.spaces.add")
            end
        end
    end

    local before = #spaces.spacesForScreen(screen)
    spaces.toggleMissionControl()
    local add = waitFor(addButton, 2)
    if add then
        add:performAction("AXPress")
        hs.timer.usleep(300000)
    else
        print("addSpaceToScreen: no mc.spaces.add for screen " .. screen:name())
    end
    spaces.toggleMissionControl()
    return add and waitFor(function() return #spaces.spacesForScreen(screen) > before end, 2)
end

function createSpaceAndMoveWindow()
    local win = getGoodFocusedWindow(true)
    if not win then return end
    local screen = win:screen()
    if not addSpaceToScreen(screen) then
        flashScreen(screen)
        return
    end
    local allSpaces = spaces.spacesForScreen(screen)
    local i = hs.fnutils.indexOf(allSpaces, spaces.activeSpaceOnScreen(screen))
    carryWindow(win, #allSpaces - i, "right", function() win:maximize() end)
end

-- cmd+alt+ctrl+n (new space + move window) now lives in the KEYMAP table.

-----------------------------------------------
-- Finder PgupPgdn Override
-----------------------------------------------

local function remapPageKeys(appName)
    return function(event)
        if hs.application.frontmostApplication():name() == "Finder" then
            if event:getKeyCode() == hs.keycodes.map["pageup"] then
                hs.eventtap.keyStroke({"cmd", "shift"}, "[")  -- Previous Tab
                return true  -- Block original Page Up in Finder
            elseif event:getKeyCode() == hs.keycodes.map["pagedown"] then
                hs.eventtap.keyStroke({"cmd", "shift"}, "]")  -- Next Tab
                return true  -- Block original Page Down in Finder
            end
        end
        return false  -- Let the original key action pass through
    end
end

-- Create an event listener for key presses
-- Global: a local tap is garbage collected after init.lua returns and stops silently
pageKeyListener = hs.eventtap.new({hs.eventtap.event.types.keyDown}, remapPageKeys("Finder"))
pageKeyListener:start()

-----------------------------------------------
-- Control + Mouse Left/Right
-----------------------------------------------

local spaces = require "hs.spaces"
local accumulatedDx = 0  -- Store accumulated mouse movement delta
local lastEventTime = os.clock()  -- Store time of the last event


function mapMouseCtrlMovement(event)
    local flags = event:getFlags()
    local dx = event:getProperty(hs.eventtap.event.properties.mouseEventDeltaX)
    local currentTime = os.clock()  -- Get current time
    local deltaTime = currentTime - lastEventTime  -- Calculate elapsed time
    lastEventTime = currentTime  -- Update time of the last event


    if flags.ctrl then  -- if ctrl key is pressed
        accumulatedDx = accumulatedDx + dx  -- Accumulate mouse movement deltas

        local uuid = hs.mouse.getCurrentScreen()
        local currentSpace = spaces.activeSpaceOnScreen(uuid)
        local userSpaces=nil
        for k,v in pairs(spaces.allSpaces()) do
            userSpaces=v
            if k==uuid then break end
        end

        if accumulatedDx > 100 then  -- Check accumulated delta and elapsed time
            switchSpace(1, "left")
            accumulatedDx = 0  -- Reset accumulated delta after space switch

        elseif accumulatedDx < -100 then  -- Check accumulated delta and elapsed time
            switchSpace(1, "right")
            accumulatedDx = 0  -- Reset accumulated delta after space switch
        end

    accumulatedDx = 0  -- Reset accumulated delta when ctrl is not pressed  
    end

    return true
end

function mapMouseCtrl(event)
    local eventType = event:getType()
    local flags = event:getFlags()
    local buttonNumber = event:getProperty(hs.eventtap.event.properties.mouseEventButtonNumber)
    print("Button pressed: " .. buttonNumber)

    if flags.ctrl then  -- if ctrl key is pressed
        local screen = hs.mouse.getCurrentScreen()
        local currentSpace = spaces.activeSpaceOnScreen(screen)
        local userSpaces = nil
        for _, v in pairs(spaces.allSpaces()) do
            userSpaces = v
        end

        if eventType == hs.eventtap.event.types.otherMouseDown or eventType == hs.eventtap.event.types.otherMouseUp then
            if buttonNumber == 3 then  -- Mouse back button pressed
                switchSpace(1, "left")
            elseif buttonNumber == 4 then  -- Mouse forward button pressed
                switchSpace(1, "right")
            end
        end
    end

    return true
end

mvMouseCtrl = hs.eventtap.new({hs.eventtap.event.types.otherMouseDown, hs.eventtap.event.types.otherMouseUp}, mapMouseCtrl)
-- mvMouseCtrl:start()


-----------------------------------------------
-- Control + Scroll Wheel = Horizontal Scroll
-----------------------------------------------

-- Ctrl + scroll wheel = horizontal scroll
local horizontalScrollTap = hs.eventtap.new(
  {hs.eventtap.event.types.scrollWheel},
  function(event)
    if event:getFlags():containExactly({"ctrl"}) then
      local props = hs.eventtap.event.properties
      local dy = event:getProperty(props.scrollWheelEventDeltaAxis1)
      local dyPt = event:getProperty(props.scrollWheelEventPointDeltaAxis1)
      local dyFix = event:getProperty(props.scrollWheelEventFixedPtDeltaAxis1)

      event:setProperty(props.scrollWheelEventDeltaAxis1, 0)
      event:setProperty(props.scrollWheelEventPointDeltaAxis1, 0)
      event:setProperty(props.scrollWheelEventFixedPtDeltaAxis1, 0)

      event:setProperty(props.scrollWheelEventDeltaAxis2, dy)
      event:setProperty(props.scrollWheelEventPointDeltaAxis2, dyPt)
      event:setProperty(props.scrollWheelEventFixedPtDeltaAxis2, dyFix)

      event:setFlags({})
      return false
    end
    return false
  end
)

-- horizontalScrollTap:start()

-----------------------------------------------
-- KEYMAP: single source of truth
-----------------------------------------------
-- Every shortcut is declared once here. keymap.lua binds the ones
-- it owns (fn/app), generates the Lunette config (lunette=...), and
-- draws the cheatsheet from this same table. doc=true rows are bound
-- by eventtaps above and appear in the cheatsheet for completeness.

local keymap = require("keymap")

KEYMAP = {
  -- Window (Lunette)
  { group = "Window", mods = {"ctrl", "alt"}, key = "left",   label = "Left Half",    lunette = "leftHalf" },
  { group = "Window", mods = {"ctrl", "alt"}, key = "right",  label = "Right Half",   lunette = "rightHalf" },
  { group = "Window", mods = {"ctrl", "alt"}, key = "up",     label = "Top Half",     lunette = "topHalf" },
  { group = "Window", mods = {"ctrl", "alt"}, key = "down",   label = "Bottom Half",  lunette = "bottomHalf" },
  { group = "Window", mods = {"ctrl", "alt"}, key = "u",      label = "Top Left",     lunette = "topLeft" },
  { group = "Window", mods = {"ctrl", "alt"}, key = "i",      label = "Top Right",    lunette = "topRight" },
  { group = "Window", mods = {"ctrl", "alt"}, key = "j",      label = "Bottom Left",  lunette = "bottomLeft" },
  { group = "Window", mods = {"ctrl", "alt"}, key = "k",      label = "Bottom Right", lunette = "bottomRight" },
  { group = "Window", mods = {"ctrl", "alt"}, key = "return", label = "Full Screen",  lunette = "fullScreen" },

  -- Spaces
  { group = "Spaces", mods = {"ctrl", "cmd"}, key = "pagedown", label = "Move window to next space",
    fn = function() moveWindowOneSpace("right") end },
  { group = "Spaces", mods = {"ctrl", "cmd"}, key = "pageup",   label = "Move window to prev space",
    fn = function() moveWindowOneSpace("left") end },
  { group = "Spaces", mods = {"alt", "ctrl"}, key = "n", label = "New space + move window",
    fn = createSpaceAndMoveWindow },

  -- -- Switcher (bound by eventtap above)
  -- { group = "Switcher", mods = {"cmd"},          key = "tab", label = "Next window",     doc = true },
  -- { group = "Switcher", mods = {"cmd", "shift"}, key = "tab", label = "Previous window", doc = true },

  -- -- Finder (bound by eventtap above, Finder only)
  -- { group = "Finder", mods = {}, key = "pageup",   label = "Previous tab", doc = true },
  -- { group = "Finder", mods = {}, key = "pagedown", label = "Next tab",     doc = true },

  -- -- Mouse / scroll (bound by eventtap above)
  -- { group = "Mouse", chordText = "⌃scroll", label = "Horizontal scroll", doc = true },

  -- Help (self-documenting: the cheatsheet toggle lives in the table too)
  { group = "Help", mods = {"cmd", "alt", "ctrl"}, key = "/", label = "Toggle this cheatsheet",
    fn = function() keymap.toggle(KEYMAP) end },
}

keymap.bindAll(KEYMAP)
spoon.Lunette:bindHotkeys(keymap.toLunette(KEYMAP))
