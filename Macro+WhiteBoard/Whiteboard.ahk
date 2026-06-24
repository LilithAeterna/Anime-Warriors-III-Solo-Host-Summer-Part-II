#Requires AutoHotkey v2.0
#SingleInstance Force
#Include OCR.ahk
#Include Gdip_All.ahk
#Include Gdip_ImageSearch.ahk

Persistent()
SetWinDelay(-1)
CoordMode("Mouse", "Screen")
CoordMode("Pixel", "Screen")
CoordMode("ToolTip", "Screen")
DetectHiddenWindows(true)
SendMode("Event")
SetKeyDelay(20, 20)
SetMouseDelay(10)

; DPI fix so windows/boxes do not grow on 125%/150% scaling.
try DllCall("User32\SetProcessDpiAwarenessContext", "Ptr", -4, "Int")
catch {
    try DllCall("User32\SetProcessDPIAware")
}

global __gdipToken := 0
OnExit(Shutdown)

; -----------------------------
; Global state
; -----------------------------
global mainGui := ""
global ocrRegionGui := ""
global ocrTestGui := ""
global ocrTestBtn := ""
global ocrTestText := ""
global specialMarkerGui := ""
global specialColorRegionGui := ""
global pickPreviewGui := ""
global pickPreviewBar := ""
global pickPreviewText := ""
global cameraPointOverlayGuis := []
global OcrRegionVisible := false
global ActiveOCRRegionNodeId := 0
global SpecialColorRegionVisible := false
global ActiveSpecialColorRegionNodeId := 0

global Nodes := Map()
global HwndToNode := Map()
global HwndToConnector := Map()
global Links := []
; Tracks every GUI control used for line segments so deleted links can be
; fully destroyed, not only hidden. This prevents stuck/ghost lines after
; many smart-routed line edits.
global AllLineControls := []
global NextNodeId := 0
; Optional explicit start nodes. Right-click any box -> Start on this function.
; This lets saved loop boards start from the intended box even when every box has an incoming link.
global MainStartNodeId := 0
global DisconnectStartNodeId := 0

global Running := false
global FlowRunGeneration := 0
global FlowNodeRunSeq := 0
global FlowCycleMode := false
global FlowCycleStarted := false
global BusyOCR := false
global ScanMs := 900
global ScrollDelayMs := 150

global PendingConnector := ""
global PendingFailConnector := ""
global PendingBreakConnector := ""
global PendingPick := ""
; Used to detect double-clicks on connector dots.
global LastConnectorClickId := 0
global LastConnectorClickSide := ""
global LastConnectorClickKind := ""
global LastConnectorClickTick := 0
global LastHoverConnectorHwnd := 0

global DragNodeId := 0
global DragOffX := 0
global DragOffY := 0
global BoardPanActive := false
global BoardPanHidden := false
global BoardPanLastX := 0
global BoardPanLastY := 0
global IsWhiteboardMoving := false
global LastFastLinkRedrawTick := 0
global FastLinkRedrawMs := 45

global BoardX := 160
global BoardY := 10
global NodeW := 138
global NodeH := 64

global statusCtrl := ""
global runBtn := ""
global ocrRegionBtn := ""
global saveBtn := ""
global loadBtn := ""
global nodeSearchEdit := ""
global leftImagePath := ""
global leftImageCtrl := ""
global leftImageTextCtrl := ""
global leftImageBtn := ""
global leftImageClearBtn := ""
global leftImageOffsetX := 0
global leftImageOffsetY := 0
global leftImageDragging := false
global leftImageLastMouseX := 0
global leftImageLastMouseY := 0
global leftImageViewW := 150
global leftImageViewH := 720
global leftImageSrcBitmap := 0
global leftImageBmpHwnd := 0
global leftImageImgW := 0
global leftImageImgH := 0
global leftImageLastRedrawTick := 0
global NodeSearchRows := []
global NodeSearchRowTypes := []
global NodeSearchRowDescs := []
global NodeSearchDefs := []
global NodeSearchOpen := false
global HwndToSearchRow := Map()
global LastSearchTooltipHwnd := 0
global searchHoverGui := ""
global searchHoverText := ""
global SaveFile := A_ScriptDir "\FlowWhiteboard_Save.ini"
global AppConfigFile := A_ScriptDir "\FlowWhiteboard_App.ini"
global LoadingBoard := false

global settingsCtrl := ""
global settingsGui := ""
global autoDisconnectCheckCtrl := ""
global portConnectCheckCtrl := ""

global DisconnectAutoCheck := false
global DisconnectCheckMs := 20000
global DisconnectCheckBusy := false
global DisconnectRecoveryActive := false
global DisconnectRecoveryWasRunning := false
global MainFlowHaltedByDisconnect := false
global MainFlowRestartRequested := false
global RestartMainFlowAfterDisconnectRoute := false
global DisconnectBoardGui := ""
global DisconnectStatusCtrl := ""
global DisconnectBoardOpen := false
global DisconnectFlowActiveCount := 0
global DisconnectFlowCompleted := false
global DisconnectBitmap := 0
global DisconnectGdipReady := false

; Status overlay is shown outside the Roblox client while running.
; Keep it visible during OCR/color capture and avoid re-showing it every update so it does not flash.
global statusOverlayGui := ""
global statusOverlayText := ""
global StatusLastText := ""
global StatusOverlaySuppressed := false
global StatusOverlayVisible := false
global StatusOverlayLastX := -99999
global StatusOverlayLastY := -99999
global StatusOverlayLastW := 0
global StatusOverlayLastH := 0
global StatusOverlayLastTextShown := ""

; Port sync / party barrier system. Uses relay URL when set, otherwise local shared files keyed by password.
global connectCtrl := ""
global portHostListCtrl := ""
global portHostOverlayGui := ""
global portHostOverlayCtrl := ""
global PortDisplayName := ""
global PortConnectEnabled := false
global PortPassword := ""
global PortRelayUrl := ""
global PortLastRelayResponse := ""
global PortBaseDir := SharedPortBaseDir()
global PortInstanceId := A_Now "_" A_TickCount "_" Random(10000, 99999)
global PortPeerTimeoutMs := 6500
global PortSyncSeq := 0
global PortLastStage := ""

; -----------------------------
; Classes
; -----------------------------
class NodeData {
    __New(id, type, x, y) {
        global NodeW, NodeH
        this.id := id
        this.type := type
        this.board := "main"
        this.x := x
        this.y := y
        this.w := NodeW
        this.h := NodeH
        this.bg := ""
        this.ctrl := ""
        this.connectors := Map()
        this.failConnectors := Map()
        this.breakConnectors := Map()
        this.lastTrigger := 0

        ; Port sync/barrier. Double-middle-click supported nodes to toggle.
        this.syncEnabled := 0
        ; Break/stop-line cancellation used by green stop connectors.
        this.stopRequested := false
        this.flowCancelled := false

        ; OCR
        this.targetText := ""
        ; 1 = match the full word/phrase. 0 = allow partial text, e.g. target "Sta" matches OCR word "Start".
        this.ocrFullTextMatch := 1
        this.lastOCRText := ""
        this.ocrX := 500
        this.ocrY := 140
        this.ocrW := 420
        this.ocrH := 160
        ; Dynamic Roblox-client-relative OCR region fallback.
        ; Stores percentages, so the OCR box follows Roblox if the client is moved OR resized.
        this.ocrUseRel := 0
        this.ocrRelX := ""
        this.ocrRelY := ""
        this.ocrRelW := ""
        this.ocrRelH := ""
        this.ocrPickClientX := ""
        this.ocrPickClientY := ""
        this.ocrPickClientW := ""
        this.ocrPickClientH := ""

        ; Color detection
        this.colorX := ""          ; exact absolute screen X saved when picked
        this.colorY := ""          ; exact absolute screen Y saved when picked
        this.colorRelX := ""       ; Roblox-client-relative X fallback
        this.colorRelY := ""       ; Roblox-client-relative Y fallback
        this.colorUseRel := 0       ; 1 when the pick was inside Roblox
        this.colorPickClientX := "" ; Roblox client screen X at pick time
        this.colorPickClientY := "" ; Roblox client screen Y at pick time
        this.colorPickClientW := "" ; Roblox client width at pick time
        this.colorPickClientH := "" ; Roblox client height at pick time
        this.colorHex := "0xFFFFFF"
        this.tolerance := 8
        ; If this node has a red fail line, choose how it decides to follow that fail/break route.
        ; count = check N times. seconds = keep checking until N seconds passes.
        this.failCheckMode := "count"
        this.failCheckLimit := 5
        this.failCheckSeconds := 5
        ; Disconnect Route Enabler: for main OCR/color wait boxes.
        ; If enabled and the target is not found within this many seconds, run the left disconnect route, then restart the main board from the beginning.
        this.disconnectRouteEnabled := 0
        this.disconnectRouteTimeoutSec := 20
        ; Continue-until-not-found: for Text Click / Color Click click boxes.
        ; 1 = after a click, recheck 3 times every 300ms; click again if still found; continue only after all 3 checks miss.
        this.continueUntilNotFound := 0

        ; Timer
        this.seconds := 20

        ; Resize Client
        this.resizeClientW := 1280
        this.resizeClientH := 720

        ; Scroll
        this.scrollAmount := 5
        ; Delay between each wheel tick for Scroll Up / Scroll Down nodes.
        this.scrollDelayMs := 150

        ; Key press
        this.keyName := "Space"
        this.keyCount := 1
        this.keyDelayMs := 100
        this.keyPressMs := 35

        ; Roblox/Natro-style deeplink join
        this.joinInput := ""
        this.joinPlaceId := "1537690962"
        this.joinCodeType := "None"       ; None, LinkCode, ShareCode, CustomDeeplink
        this.joinServerCode := ""
        this.joinCloseFirst := 0

        ; Click
        this.clickX := ""           ; exact absolute screen X saved when picked
        this.clickY := ""           ; exact absolute screen Y saved when picked
        this.clickRelX := ""        ; Roblox-client-relative X fallback
        this.clickRelY := ""        ; Roblox-client-relative Y fallback
        this.clickUseRel := 0        ; 1 when the pick was inside Roblox
        this.clickPickClientX := "" ; Roblox client screen X at pick time
        this.clickPickClientY := "" ; Roblox client screen Y at pick time
        this.clickPickClientW := "" ; Roblox client width at pick time
        this.clickPickClientH := "" ; Roblox client height at pick time

        ; Camera Rotate
        this.cameraStartX := ""
        this.cameraStartY := ""
        this.cameraEndX := ""
        this.cameraEndY := ""
        this.cameraDragMs := 220

        ; Special Function
        this.specialAutoStarted := false
        this.specialRunning := false
        ; Prevent stale queued flow callbacks from starting Auto Wagon again
        ; right after it already completed. Runtime-only, not saved to INI.
        this.specialSuppressUntil := 0

        ; Special Color
        this.specialColor2Hex := "0xFFFFFF"
        this.specialDelay := 1.0
        this.specialRegionX := 500
        this.specialRegionY := 140
        this.specialRegionW := 420
        this.specialRegionH := 160
        ; Dynamic Roblox-client-relative Special Color second-region fallback.
        this.specialRegionUseRel := 0
        this.specialRegionRelX := ""
        this.specialRegionRelY := ""
        this.specialRegionRelW := ""
        this.specialRegionRelH := ""
        this.specialRegionPickClientX := ""
        this.specialRegionPickClientY := ""
        this.specialRegionPickClientW := ""
        this.specialRegionPickClientH := ""
    }
}

class LinkData {
    __New(fromId, fromSide, toId, toSide, kind := "normal", isLoop := 0) {
        this.fromId := fromId
        this.fromSide := fromSide
        this.toId := toId
        this.toSide := toSide
        ; kind = normal, fail, or break. Fail links are red and run only when checks fail. Break links are green and stop other parallel branches when this box passes.
        this.kind := kind
        this.isLoop := isLoop
        this.board := "main"
        ; Per red fail/break-line trigger. "node" keeps old saves compatible.
        this.triggerMode := "node"        ; node, count, seconds
        this.triggerCount := 5
        this.triggerSeconds := 5
        ; Comma-separated sibling fail-link destination node ids to suppress when this red line has priority.
        this.stopSiblingFailTargets := ""
        this.ctrls := []
    }
}

; -----------------------------
; GUI setup
; -----------------------------
mainGui := Gui("+Resize -DPIScale", "AHK v2 Flow Whiteboard")
mainGui.BackColor := "FFFFFF"
mainGui.SetFont("s9", "Segoe UI")
mainGui.OnEvent("Close", (*) => ExitApp())
mainGui.OnEvent("Size", GuiSize)

mainGui.AddText("x10 y10 w68 h24 +0x200", "Flow Controls")
settingsCtrl := mainGui.AddText("x84 y10 w61 h24 +Border +Center +0x200 c000000", "⚙")
settingsCtrl.OnEvent("Click", (*) => ShowSettingsGui())
settingsCtrl.OnEvent("ContextMenu", (*) => ShowSettingsGui())
connectCtrl := settingsCtrl

; Hidden until Connect is ON. Shows only anonymous One Piece names, never password/IP/port.
portHostListCtrl := mainGui.AddText("x925 y10 w185 h120 +Border +0x200 Hidden", "")

runBtn := mainGui.AddButton("x10 y38 w135 h30", "Start Flow")
runBtn.OnEvent("Click", (*) => ToggleRun())
ocrRegionBtn := mainGui.AddButton("x10 y74 w135 h30", "Show OCR Region")
ocrRegionBtn.OnEvent("Click", (*) => ToggleOcrRegion())
saveBtn := mainGui.AddButton("x10 y110 w64 h28", "Save")
saveBtn.OnEvent("Click", (*) => SaveBoard(true))
loadBtn := mainGui.AddButton("x81 y110 w64 h28", "Load")
loadBtn.OnEvent("Click", (*) => LoadBoard(true, true))

mainGui.AddText("x10 y150 w135 h18 +0x200", "Add box search")
InitNodeSearchDefs()
nodeSearchEdit := mainGui.AddEdit("x10 y170 w135 h22", "")
nodeSearchEdit.OnEvent("Change", NodeSearchChanged)
try nodeSearchEdit.OnEvent("Focus", (*) => ShowNodeSearchList())
CreateNodeSearchRows()
UpdateNodeSearchRows()
CreateLeftImagePanel()
CreateSearchHoverGui()
CreateStatusOverlayGui()
LoadAppConfig()

mainGui.AddText("x10 y390 w135 h132 +Border", "How to use:`n1. Click/search to add a box.`n2. Drag boxes with left click.`n3. Ctrl + drag the board to pan all boxes.`n4. Box drag redraws only connected lines.`n5. Click side dots to connect.`n6. Double-click dots to disconnect.`n7. Right-click boxes to edit.")
statusCtrl := mainGui.AddText("x10 y585 w135 h95 +Border", "Paused. Search and add a box to start.")

; separator line
sep := mainGui.AddProgress("x150 y0 w2 h720 Range0-100 cC8C8C8 BackgroundC8C8C8 -Smooth")
sep.Value := 100

mainGui.Show("w1120 h720")
CreateOcrRegionGui()
CreateOcrTestGui()
CreateSpecialColorRegionGui()
LoadBoard(false)
if DisconnectAutoCheck
    SetAutoDisconnectCheck(true, false)

OnMessage(0x201, WM_LBUTTONDOWN)
OnMessage(0x203, WM_LBUTTONDBLCLK)
OnMessage(0x207, WM_MBUTTONDOWN)
OnMessage(0x208, WM_MBUTTONUP)
OnMessage(0x209, WM_MBUTTONDBLCLK)
OnMessage(0x204, WM_RBUTTONDOWN)
OnMessage(0x200, WM_MOUSEMOVE)
OnMessage(0x84, WM_NCHITTEST)
SetTimer(DragMove, 0)
SetTimer(SyncActiveOcrRegion, 250)
SetTimer(SyncActiveSpecialColorRegion, 250)

#HotIf HasPendingPick()
MButton::HandleMiddlePick()
#HotIf

F1::ToggleRun()
F2::ToggleOcrRegion()
Esc::{
    global Running, FlowCycleMode, FlowCycleStarted, mainGui, PendingPick, runBtn, PortConnectEnabled, FlowRunGeneration
    if IsObject(PendingPick) {
        PendingPick := ""
        StopPickPreview()
        CancelCameraRotatePointEdit()
        SetStatus("Pick cancelled.")
        return
    }
    if Running {
        FlowRunGeneration += 1
        Running := false
        FlowCycleMode := false
        FlowCycleStarted := false
        SetTimer(ScanRootOCRs, 0)
        if PortConnectEnabled
            PortSetStage("idle")
        try runBtn.Text := "Start Flow"
        ReleaseSpecialKeys()
        HideSpecialMarker()
        HideStatusOverlay()
        try mainGui.Show()
        SetStatus("Stopped flow. Use the window X button to close the macro.")
    } else {
        SetStatus("Flow is already stopped. Use the window X button to close the macro.")
    }
}

; -----------------------------
; Basic GUI helpers
; -----------------------------
AddLeftButton(text, y, fn) {
    global mainGui
    btn := mainGui.AddButton("x10 y" y " w135 h30", text)
    btn.OnEvent("Click", (*) => fn())
}


CreateSearchHoverGui() {
    global searchHoverGui, searchHoverText
    searchHoverGui := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x20 -DPIScale", "Search description")
    searchHoverGui.BackColor := "202020"
    searchHoverGui.SetFont("s9 cFFFFFF", "Segoe UI")
    searchHoverGui.MarginX := 8
    searchHoverGui.MarginY := 1
    searchHoverText := searchHoverGui.AddText("x6 y2 w398 h17 +0x200", "")
    searchHoverGui.Show("Hide")
}

ShowSearchHover(desc) {
    global searchHoverGui, searchHoverText, mainGui
    if (!IsObject(searchHoverGui) || !IsObject(searchHoverText))
        return
    MouseGetPos(&mx, &my)
    searchHoverText.Value := desc

    ; Put the description above the actual mouse cursor, not in the middle of the screen.
    ; Clamp to the visible desktop so it doesn't go off-screen near the top/edges.
    tipW := 410
    tipH := 22
    x := mx - 10
    y := my - tipH - 10
    if (y < 0)
        y := my + 20
    if (x < 0)
        x := 0
    if (x + tipW > A_ScreenWidth)
        x := A_ScreenWidth - tipW

    searchHoverGui.Show("x" x " y" y " w" tipW " h" tipH " NoActivate")
}

HideSearchHover() {
    global searchHoverGui
    try searchHoverGui.Hide()
}

InitNodeSearchDefs() {
    global NodeSearchDefs
    NodeSearchDefs := [
        {label: "Text Search", type: "OCR", desc: "Recognize characters to check if its valid for a check", keywords: "ocr text word recognize character validate check"},
        {label: "Text Click", type: "OCRCLICK", desc: "Check for the text within a region and click its location", keywords: "ocr text word region click location found"},
        {label: "Color Search", type: "COLOR", desc: "Check for color on exact coordinates", keywords: "exact coordinate pixel color wait"},
        {label: "Color Search Client", type: "COLORCLIENT", desc: "Check for color on entire Roblox client", keywords: "entire roblox client color scan wait"},
        {label: "Color Click", type: "COLORCLICK", desc: "Check for color on entire Roblox client, then click the location where it is found", keywords: "entire roblox client color scan click found location"},
        {label: "Color Click & Click", type: "SPECIALCOLOR", desc: "Check for color on entire Roblox client, then check a second color in a region box after a delay, re-check it, and click where it is found", keywords: "special color first second region delay recheck click"},
        {label: "Resize Client", type: "RESIZECLIENT", desc: "Resize Roblox client/game area to a chosen resolution and center the window", keywords: "resize client roblox resolution window 1280 720"},
        {label: "Timer", type: "TIMER", desc: "Set a delay for the next function", keywords: "delay wait seconds time"},
        {label: "Left Click", type: "LEFTCLICK", desc: "Do a left click on a set coordinate", keywords: "click mouse left coordinate"},
        {label: "Right Click", type: "RIGHTCLICK", desc: "Do a right click on a set coordinate", keywords: "click mouse right coordinate"},
        {label: "Scroll Up", type: "SCROLLUP", desc: "Scroll up at a set coordinate using mouse wheel up", keywords: "scroll wheel up coordinate mouse"},
        {label: "Scroll Down", type: "SCROLLDOWN", desc: "Scroll down at a set coordinate using mouse wheel down", keywords: "scroll wheel down coordinate mouse"},
        {label: "Key Press", type: "KEY", desc: "Press any keyboard key one or more times", keywords: "key keyboard press hotkey repeat delay hold"},
        {label: "Join Place Deeplink", type: "JOINPLACE", desc: "Join a Roblox place ID, public game link, private server link, or share link using Natro-style deeplink", keywords: "natro deeplink roblox join place id game link private server share link reconnect"},
        {label: "Camera Rotate", type: "CAMROTATE", desc: "Hold right click at a start point and move relative mouse delta to rotate the camera", keywords: "camera rotate turn drag right click mouse view aim look"},
        {label: "Auto Wagon Walker", type: "SPECIAL", desc: "Walk to wagon", keywords: "special function wagon movement color recenter walk jump zoom"}
    ]
}

CreateNodeSearchRows() {
    global mainGui, NodeSearchRows, NodeSearchRowTypes, NodeSearchRowDescs, HwndToSearchRow
    NodeSearchRows := []
    NodeSearchRowTypes := []
    NodeSearchRowDescs := []
    HwndToSearchRow := Map()
    rowY := 198
    Loop 16 {
        row := mainGui.AddText("x10 y" rowY " w135 h16 +0x200", "")
        row.SetFont("s9", "Segoe UI")
        row.OnEvent("Click", AddNodeFromSearchRow.Bind(A_Index))
        row.OnEvent("ContextMenu", AddDisconnectNodeFromSearchRow.Bind(A_Index))
        NodeSearchRows.Push(row)
        NodeSearchRowTypes.Push("")
        NodeSearchRowDescs.Push("")
        HwndToSearchRow[row.Hwnd] := A_Index
        rowY += 16
    }
}

NodeSearchChanged(ctrl, *) {
    global NodeSearchOpen
    NodeSearchOpen := true
    UpdateNodeSearchRows()
}

ShowNodeSearchList(*) {
    global NodeSearchOpen
    NodeSearchOpen := true
    UpdateNodeSearchRows()
}

HideNodeSearchList(*) {
    global NodeSearchOpen, NodeSearchRows, NodeSearchRowTypes, NodeSearchRowDescs, LastSearchTooltipHwnd
    NodeSearchOpen := false
    LastSearchTooltipHwnd := 0
    HideSearchHover()
    Loop NodeSearchRows.Length {
        NodeSearchRowTypes[A_Index] := ""
        try NodeSearchRowDescs[A_Index] := ""
        try NodeSearchRows[A_Index].Value := ""
        try NodeSearchRows[A_Index].Opt("+Hidden")
    }
    ShowLeftImagePanel(true)
}

UpdateNodeSearchRows(*) {
    global nodeSearchEdit, NodeSearchDefs, NodeSearchRows, NodeSearchRowTypes, NodeSearchRowDescs, NodeSearchOpen
    query := ""
    try query := StrLower(Trim(nodeSearchEdit.Value))

    if (!NodeSearchOpen && query = "") {
        HideNodeSearchList()
        return
    }

    ShowLeftImagePanel(false)

    matches := []
    for _, def in NodeSearchDefs {
        haystack := StrLower(def.label " " def.type " " def.keywords)
        if (query = "" || InStr(haystack, query))
            matches.Push(def)
    }

    Loop NodeSearchRows.Length {
        row := NodeSearchRows[A_Index]
        if (A_Index <= matches.Length) {
            def := matches[A_Index]
            NodeSearchRowTypes[A_Index] := def.type
            try NodeSearchRowDescs[A_Index] := def.label " - " def.desc
            try row.Value := def.label
            row.Opt("-Hidden")
        } else {
            NodeSearchRowTypes[A_Index] := ""
            try NodeSearchRowDescs[A_Index] := ""
            try row.Value := ""
            row.Opt("+Hidden")
        }
    }
}


CreateLeftImagePanel() {
    global leftImageBtn, leftImageClearBtn, leftImageCtrl, leftImageTextCtrl, leftImagePath

    ; Left GUI image/background feature removed.
    ; Keep these variables blank so older helper calls stay harmless.
    leftImageBtn := ""
    leftImageClearBtn := ""
    leftImageCtrl := ""
    leftImageTextCtrl := ""
    leftImagePath := ""
}

ShowLeftImagePanel(show := true) {
    ; Image/Clear buttons and background image were removed.
    return
}

LeftGuiImageFolder() {
    ; Kept only so old saved boards or stale calls do not crash.
    return A_ScriptDir "\\images"
}

PickLeftGuiImage(*) {
    SetStatus("Left GUI image option was removed.")
}

ClearLeftGuiImage(*) {
    global leftImagePath, leftImageOffsetX, leftImageOffsetY
    leftImagePath := ""
    leftImageOffsetX := 0
    leftImageOffsetY := 0
    SetStatus("Left GUI image/background removed.")
}

LoadLeftGuiImage(path := "") {
    global leftImagePath, leftImageOffsetX, leftImageOffsetY
    leftImagePath := ""
    leftImageOffsetX := 0
    leftImageOffsetY := 0
    return false
}

LoadLeftBackgroundSource(forceReload := false) {
    return false
}

RefreshLeftBackgroundViewport(force := false) {
    return false
}

ClearLeftBackgroundBitmapHandles() {
    global leftImagePath, leftImageSrcBitmap, leftImageBmpHwnd, leftImageImgW, leftImageImgH
    leftImagePath := ""
    leftImageSrcBitmap := 0
    leftImageBmpHwnd := 0
    leftImageImgW := 0
    leftImageImgH := 0
}

IsLeftImageNoDragHwnd(hwnd) {
    global connectCtrl, runBtn, ocrRegionBtn, saveBtn, loadBtn, nodeSearchEdit, HwndToSearchRow
    if (hwnd = 0)
        return false
    for _, ctrl in [connectCtrl, runBtn, ocrRegionBtn, saveBtn, loadBtn, nodeSearchEdit] {
        try {
            if (IsObject(ctrl) && ctrl.Hwnd = hwnd)
                return true
        }
    }
    if HwndToSearchRow.Has(hwnd)
        return true
    return false
}

IsMouseInLeftGuiPane() {
    return false
}

WM_MBUTTONDOWN(wParam, lParam, msg, hwnd) {
    ; Background-image dragging removed. Leave middle-click free for normal board behavior.
    return
}

WM_MBUTTONUP(wParam, lParam, msg, hwnd) {
    return
}

AddNodeFromSearchRow(rowIndex, *) {
    global NodeSearchRowTypes, nodeSearchEdit, NodeSearchOpen, LastSearchTooltipHwnd
    if (rowIndex < 1 || rowIndex > NodeSearchRowTypes.Length)
        return
    type := NodeSearchRowTypes[rowIndex]
    if (type = "")
        return
    AddNode(type)
    HideSearchHover()
    LastSearchTooltipHwnd := 0
    try nodeSearchEdit.Value := ""
    NodeSearchOpen := false
    HideNodeSearchList()
}

AddDisconnectNodeFromSearchRow(rowIndex, *) {
    global NodeSearchRowTypes, nodeSearchEdit, NodeSearchOpen, LastSearchTooltipHwnd, DisconnectAutoCheck
    if (rowIndex < 1 || rowIndex > NodeSearchRowTypes.Length)
        return
    type := NodeSearchRowTypes[rowIndex]
    if (type = "")
        return
    if !DisconnectAutoCheck
        SetAutoDisconnectCheck(true, false)
    EnsureDisconnectBoardGui()
    ShowDisconnectBoard()
    AddNode(type, "", "", 0, false, "disconnect")
    HideSearchHover()
    LastSearchTooltipHwnd := 0
    try nodeSearchEdit.Value := ""
    NodeSearchOpen := false
    HideNodeSearchList()
}

GuiSize(guiObj, minMax, width, height) {
    global statusCtrl, portHostListCtrl
    try statusCtrl.Move(10, Max(585, height - 135), 135, 95)
    try PositionPortHostList(width, height)
}

Shutdown(*) {
    global DisconnectBitmap, __gdipToken
    ; Manual save only. Do not auto-save on exit.
    try SaveAppConfig()
    try PortCleanup()
    try {
        if DisconnectBitmap
            Gdip_DisposeImage(DisconnectBitmap)
        if __gdipToken
            Gdip_Shutdown(__gdipToken)
    }
}

SetStatus(text) {
    global statusCtrl, Running, StatusLastText
    prevText := StatusLastText
    StatusLastText := text

    ; Only repaint the left status control when the text actually changed.
    ; Repainting the same value repeatedly made the status look like it was flashing.
    if (text != prevText) {
        try statusCtrl.Value := text
    }

    ; Do not use normal ToolTip while running. It can be captured by OCR / PixelSearch.
    ToolTip()

    if Running
        ShowStatusOverlay(text)
    else
        HideStatusOverlay()
}

CreateStatusOverlayGui() {
    global statusOverlayGui, statusOverlayText
    statusOverlayGui := Gui("+AlwaysOnTop -Caption +ToolWindow -DPIScale +E0x20", "Headless Flow Status")
    statusOverlayGui.BackColor := "202020"
    statusOverlayGui.MarginX := 6
    statusOverlayGui.MarginY := 2
    statusOverlayGui.SetFont("s8 cFFFFFF", "Segoe UI")
    statusOverlayText := statusOverlayGui.AddText("w430 h22 +0x200", "")
    statusOverlayGui.Hide()
}

ShowStatusOverlay(text := "") {
    global statusOverlayGui, statusOverlayText, StatusOverlaySuppressed, Running, StatusLastText, StatusOverlayLastTextShown
    if (!Running || StatusOverlaySuppressed)
        return
    if (text = "")
        text := StatusLastText
    if (text = "")
        return

    displayText := Shorten(StrReplace(text, "`n", " "), 120)
    try {
        ; Updating the GUI text is cheap, but do not set the same value over and over.
        if (displayText != StatusOverlayLastTextShown) {
            statusOverlayText.Value := displayText
            StatusOverlayLastTextShown := displayText
        }
        PositionStatusOverlay()
    }
}

PositionStatusOverlay() {
    global statusOverlayGui, StatusOverlayVisible, StatusOverlayLastX, StatusOverlayLastY, StatusOverlayLastW, StatusOverlayLastH
    w := 444, h := 26
    x := 8, y := 8

    ; Keep the status outside the Roblox client so OCR/color scans of Roblox cannot see it.
    if GetRobloxClientRect(&rx, &ry, &rw, &rh) {
        x := rx
        y := ry - h - 6
        if (y < 0)
            y := ry + rh + 6
        if (y + h > A_ScreenHeight)
            y := Max(0, ry - h - 6)
        if (x + w > A_ScreenWidth)
            x := Max(0, A_ScreenWidth - w - 4)
    }

    x := Round(x), y := Round(y)

    ; Calling Gui.Show on every status update causes visible flashing.
    ; Only show/move the overlay when it is hidden or its position/size actually changed.
    if (!StatusOverlayVisible || x != StatusOverlayLastX || y != StatusOverlayLastY || w != StatusOverlayLastW || h != StatusOverlayLastH) {
        try statusOverlayGui.Show("x" x " y" y " w" w " h" h " NoActivate")
        StatusOverlayVisible := true
        StatusOverlayLastX := x
        StatusOverlayLastY := y
        StatusOverlayLastW := w
        StatusOverlayLastH := h
    }
}

HideStatusOverlay() {
    global statusOverlayGui, StatusOverlayVisible
    ToolTip()
    try statusOverlayGui.Hide()
    StatusOverlayVisible := false
}

BeginScreenRead() {
    global StatusOverlaySuppressed
    StatusOverlaySuppressed := true
    ; Do not hide the status overlay during OCR/color checks.
    ; It is positioned outside Roblox, and hiding/re-showing it every scan caused the flashing.
    Sleep(1)
}

EndScreenRead() {
    global StatusOverlaySuppressed, Running, StatusLastText
    StatusOverlaySuppressed := false
    if (Running && StatusLastText != "")
        ShowStatusOverlay(StatusLastText)
}

SafePixelGetColor(x, y) {
    BeginScreenRead()
    try {
        return PixelGetColor(x, y, "RGB")
    } finally {
        EndScreenRead()
    }
}





; -----------------------------
; App settings, last loaded file, and auto disconnect check
; -----------------------------
LoadAppConfig() {
    global AppConfigFile, SaveFile, DisconnectAutoCheck
    try {
        last := IniRead(AppConfigFile, "App", "LastSaveFile", "")
        if (Trim(last) != "")
            SaveFile := last
    }
    try DisconnectAutoCheck := Round(Number(IniRead(AppConfigFile, "App", "AutoDisconnectCheck", 0))) ? true : false
}

SaveAppConfig() {
    global AppConfigFile, SaveFile, DisconnectAutoCheck
    try {
        IniWrite(SaveFile, AppConfigFile, "App", "LastSaveFile")
        IniWrite(DisconnectAutoCheck ? 1 : 0, AppConfigFile, "App", "AutoDisconnectCheck")
    }
}

ShowSettingsGui(*) {
    global settingsGui, autoDisconnectCheckCtrl, portConnectCheckCtrl, DisconnectAutoCheck, PortConnectEnabled, mainGui
    if !IsObject(settingsGui) {
        settingsGui := Gui("+AlwaysOnTop -DPIScale", "Flow Settings")
        settingsGui.SetFont("s9", "Segoe UI")
        settingsGui.MarginX := 10
        settingsGui.MarginY := 8
        autoDisconnectCheckCtrl := settingsGui.AddCheckbox("x10 y10 w220 h24", "Enable Auto Disconnect Check")
        autoDisconnectCheckCtrl.OnEvent("Click", (*) => SetAutoDisconnectCheck(autoDisconnectCheckCtrl.Value ? true : false))
        portConnectCheckCtrl := settingsGui.AddCheckbox("x10 y40 w220 h24", "Enable Connect / Port Sync")
        portConnectCheckCtrl.OnEvent("Click", (*) => SettingsTogglePortConnect())
        btnPwd := settingsGui.AddButton("x10 y72 w100 h26", "Password")
        btnPwd.OnEvent("Click", (*) => EditPortPassword(true))
        btnRelay := settingsGui.AddButton("x120 y72 w100 h26", "Relay URL")
        btnRelay.OnEvent("Click", (*) => EditPortRelayUrl(true))
        btnTest := settingsGui.AddButton("x10 y104 w210 h26", "Test Relay")
        btnTest.OnEvent("Click", (*) => TestWorkerRelay())
    }
    try autoDisconnectCheckCtrl.Value := DisconnectAutoCheck ? 1 : 0
    try portConnectCheckCtrl.Value := PortConnectEnabled ? 1 : 0
    try {
        mainGui.GetPos(&mx, &my, &mw, &mh)
        settingsGui.Show("x" (mx + 80) " y" (my + 38) " w240 h145")
    } catch {
        settingsGui.Show("w240 h145")
    }
}

SettingsTogglePortConnect() {
    global PortConnectEnabled, portConnectCheckCtrl
    TogglePortConnect()
    try portConnectCheckCtrl.Value := PortConnectEnabled ? 1 : 0
}

SetAutoDisconnectCheck(enable := true, showStatus := true) {
    global DisconnectAutoCheck, DisconnectCheckMs, autoDisconnectCheckCtrl
    DisconnectAutoCheck := enable ? true : false
    SaveAppConfig()
    if DisconnectAutoCheck {
        EnsureDisconnectBoardGui()
        ShowDisconnectBoard()
        SetTimer(AutoDisconnectTick, DisconnectCheckMs)
        SetTimer(AutoDisconnectTick, -1000)
        if showStatus
            SetStatus("Auto Disconnect Check enabled. It checks Roblox every 20 seconds and uses the left recovery board when disconnect is detected.")
    } else {
        SetTimer(AutoDisconnectTick, 0)
        if showStatus
            SetStatus("Auto Disconnect Check disabled.")
    }
    try autoDisconnectCheckCtrl.Value := DisconnectAutoCheck ? 1 : 0
}

EnsureDisconnectBoardGui() {
    global DisconnectBoardGui, DisconnectStatusCtrl
    if IsObject(DisconnectBoardGui)
        return
    DisconnectBoardGui := Gui("+Resize -DPIScale", "Disconnect Recovery Whiteboard")
    DisconnectBoardGui.BackColor := "FFFFFF"
    DisconnectBoardGui.SetFont("s9", "Segoe UI")
    DisconnectBoardGui.OnEvent("Close", (*) => HideDisconnectBoard())
    DisconnectBoardGui.OnEvent("Size", DisconnectGuiSize)
    DisconnectBoardGui.AddText("x10 y8 w300 h20 +0x200", "Disconnect recovery board")
    DisconnectStatusCtrl := DisconnectBoardGui.AddText("x10 y32 w300 h42 +Border", "Right-click a function in the search list to add it here.")
}

DisconnectGuiSize(guiObj, minMax, width, height) {
    global DisconnectStatusCtrl
    try DisconnectStatusCtrl.Move(10, 32, Max(180, width - 20), 42)
}

ShowDisconnectBoard() {
    global DisconnectBoardGui, DisconnectBoardOpen, mainGui
    EnsureDisconnectBoardGui()
    try {
        mainGui.GetPos(&mx, &my, &mw, &mh)
        x := Max(0, mx - 340)
        y := my
        DisconnectBoardGui.Show("x" x " y" y " w330 h720")
    } catch {
        DisconnectBoardGui.Show("w330 h720")
    }
    DisconnectBoardOpen := true
}

HideDisconnectBoard(*) {
    global DisconnectBoardGui, DisconnectBoardOpen
    try DisconnectBoardGui.Hide()
    DisconnectBoardOpen := false
}

SetDisconnectStatus(text) {
    global DisconnectStatusCtrl
    try DisconnectStatusCtrl.Value := text
}

InitDisconnectGdip() {
    global __gdipToken, DisconnectGdipReady, DisconnectBitmap
    if DisconnectGdipReady
        return true
    try {
        if (!__gdipToken)
            __gdipToken := Gdip_Startup()
        if (!DisconnectBitmap) {
            disconnectPath := A_ScriptDir "\nm_image_assets\general\disconnected.png"
            if FileExist(disconnectPath)
                DisconnectBitmap := Gdip_CreateBitmapFromFile(disconnectPath)
            ; Fallback keeps old saves usable even if the asset file is missing.
            if (!DisconnectBitmap || DisconnectBitmap < 1)
                DisconnectBitmap := Gdip_BitmapFromBase64("iVBORw0KGgoAAAANSUhEUgAAAGQAAAASBAMAAABft2a7AAAAElBMVEU5Oz38/Pz8/f39/f3+/v7///+Pg9IaAAAALElEQVR42mMYBcMGCAoKCikbQ4ELFIRCQQiU72wMBUqCgoIMoSSDUS100AIAwSaP+Z3P8L8AAAAASUVORK5CYII=")
        }
        DisconnectGdipReady := (DisconnectBitmap != 0)
        return DisconnectGdipReady
    } catch as e {
        SetDisconnectStatus("GDI+/disconnect image error: " Shorten(e.Message, 90))
        return false
    }
}

NatroDisconnectedDetected() {
    global DisconnectBitmap
    if !InitDisconnectGdip()
        return false
    if !GetRobloxClientRect(&x, &y, &w, &h)
        return false
    if (w <= 0 || h <= 0)
        return false
    sx := Round(x + w//2)
    sy := Round(y + h//2)
    pBMScreen := 0
    try {
        ; Natro checks the middle 200x80 area for the Roblox disconnect popup.
        pBMScreen := Gdip_BitmapFromScreen(sx "|" sy "|200|80")
        found := (Gdip_ImageSearch(pBMScreen, DisconnectBitmap, , , , , , 2) = 1)
        return found
    } catch as e {
        SetDisconnectStatus("Disconnect check error: " Shorten(e.Message, 90))
        return false
    } finally {
        if pBMScreen
            try Gdip_DisposeImage(pBMScreen)
    }
}

AutoDisconnectTick(*) {
    global DisconnectAutoCheck, DisconnectCheckBusy, DisconnectRecoveryActive, MainFlowHaltedByDisconnect
    if (!DisconnectAutoCheck || DisconnectCheckBusy || DisconnectRecoveryActive)
        return
    DisconnectCheckBusy := true
    try {
        if NatroDisconnectedDetected() {
            MainFlowHaltedByDisconnect := true
            SetStatus("Disconnect detected. Main/right flow halted until left recovery board finishes.")
            SetDisconnectStatus("Disconnect detected. Running recovery flow...")
            StartDisconnectRecoveryFlow()
        } else {
            SetDisconnectStatus("No disconnect detected. Last check: " A_Hour ":" A_Min ":" A_Sec)
        }
    } finally {
        DisconnectCheckBusy := false
    }
}

DisconnectRootIds() {
    global Nodes
    startId := GetDisconnectStartNodeId()
    if (startId)
        return [startId]
    roots := []
    for id, node in Nodes {
        if (NodeBoard(node) != "disconnect")
            continue
        if (IncomingCount(id) = 0)
            roots.Push(id)
    }
    return roots
}

StartDisconnectRecoveryFlow() {
    global DisconnectRecoveryActive, MainFlowHaltedByDisconnect, Running, DisconnectRecoveryWasRunning, DisconnectFlowActiveCount, DisconnectFlowCompleted, RestartMainFlowAfterDisconnectRoute, MainFlowRestartRequested
    if DisconnectRecoveryActive
        return
    roots := DisconnectRootIds()
    if (roots.Length = 0) {
        if RestartMainFlowAfterDisconnectRoute {
            RestartMainFlowAfterDisconnectRoute := false
            MainFlowRestartRequested := false
            MainFlowHaltedByDisconnect := false
            SetDisconnectStatus("Disconnect Route requested, but left board has no root boxes. Restarting main board without recovery.")
            RestartMainFlowFromBeginning()
            return
        }
        SetDisconnectStatus("Disconnect found, but left board has no root boxes. Main flow stays halted until Auto Disconnect Check is disabled or boxes are added.")
        return
    }
    DisconnectRecoveryWasRunning := Running
    Running := true
    DisconnectRecoveryActive := true
    DisconnectFlowCompleted := false
    DisconnectFlowActiveCount := roots.Length
    MainFlowHaltedByDisconnect := true
    for _, id in roots
        SetTimer(RunDisconnectNextNode.Bind(id), -50)
}

RunDisconnectNextNode(id, *) {
    RunDisconnectNode(id)
}

RunDisconnectNode(id, depth := 0) {
    global Nodes, DisconnectRecoveryActive, DisconnectFlowActiveCount
    if (!DisconnectRecoveryActive || !Nodes.Has(id)) {
        FinishOneDisconnectBranch()
        return
    }
    node := Nodes[id]
    if (NodeBoard(node) != "disconnect") {
        FinishOneDisconnectBranch()
        return
    }
    if NodeIsBusy(node)
        return
    node.flowBusy := true
    passed := false
    try {
        switch node.type {
            case "OCR":
                passed := CheckOCR(node)
            case "OCRCLICK":
                passed := CheckOCRClick(node)
            case "COLOR":
                passed := CheckColor(node)
            case "COLORCLIENT":
                passed := CheckColorClient(node)
            case "COLORCLICK":
                passed := CheckColorClick(node)
            case "TIMER":
                ms := Round(Max(0, node.seconds) * 1000)
                SetDisconnectStatus("Timer #" id " waiting " node.seconds " seconds...")
                node.flowBusy := false
                SetTimer(ContinueDisconnectFrom.Bind(id, false), -ms)
                return
            case "RESIZECLIENT":
                passed := DoResizeClient(node)
            case "LEFTCLICK":
                passed := DoClick(node, "Left")
            case "RIGHTCLICK":
                passed := DoClick(node, "Right")
            case "SCROLLUP":
                passed := DoScroll(node, "Up")
            case "SCROLLDOWN":
                passed := DoScroll(node, "Down")
            case "KEY":
                passed := DoKeyPress(node)
            case "JOINPLACE":
                passed := DoJoinPlace(node)
            case "SPECIAL":
                passed := RunSpecialFunctionNode(id, true)
            case "SPECIALCOLOR":
                passed := CheckSpecialColorNode(node)
            default:
                passed := false
        }
    } catch as e {
        SetDisconnectStatus("Recovery box #" id " error: " Shorten(e.Message, 100))
        passed := false
    }
    node.flowBusy := false
    ContinueDisconnectFrom(id, !passed)
}

ContinueDisconnectFrom(id, failed := false, *) {
    global DisconnectRecoveryActive, Nodes, DisconnectFlowActiveCount
    if !DisconnectRecoveryActive
        return
    if failed {
        outs := TakeTriggeredFailTargets(id)
        if (outs.Length = 0)
            outs := OutgoingLinks(id, "fail")
    } else {
        outs := OutgoingLinks(id, "normal")
    }
    filtered := []
    for _, nextId in outs {
        if (Nodes.Has(nextId) && NodeBoard(Nodes[nextId]) = "disconnect")
            filtered.Push(nextId)
    }
    if (filtered.Length = 0) {
        FinishOneDisconnectBranch()
        return
    }
    DisconnectFlowActiveCount += filtered.Length - 1
    for _, nid in filtered
        SetTimer(RunDisconnectNextNode.Bind(nid), -50)
}

FinishOneDisconnectBranch() {
    global DisconnectFlowActiveCount, DisconnectRecoveryActive, MainFlowHaltedByDisconnect, Running, DisconnectRecoveryWasRunning, RestartMainFlowAfterDisconnectRoute, MainFlowRestartRequested
    DisconnectFlowActiveCount -= 1
    if (DisconnectFlowActiveCount > 0)
        return
    DisconnectRecoveryActive := false
    if RestartMainFlowAfterDisconnectRoute {
        RestartMainFlowAfterDisconnectRoute := false
        MainFlowRestartRequested := false
        MainFlowHaltedByDisconnect := false
        SetDisconnectStatus("Disconnect Route completed. Restarting main/right board from the beginning...")
        RestartMainFlowFromBeginning()
        return
    }
    MainFlowHaltedByDisconnect := false
    Running := DisconnectRecoveryWasRunning
    SetDisconnectStatus("Recovery flow completed. Main/right flow resumed.")
    SetStatus("Disconnect recovery completed. Main/right flow resumed.")
}

CancelAllMainFlowNodesForRestart(triggerId := 0) {
    global Nodes
    for id, node in Nodes {
        if (NodeBoard(node) != "main")
            continue
        node.stopRequested := true
        node.flowCancelled := true
        try node.flowBusy := false
        try node.specialRunning := false
    }
}

RestartMainFlowFromBeginning() {
    global Nodes, Running, FlowCycleMode, FlowCycleStarted, runBtn, mainGui, ScanMs, MainFlowHaltedByDisconnect, MainFlowRestartRequested, FlowRunGeneration
    for id, node in Nodes {
        if (NodeBoard(node) != "main")
            continue
        node.stopRequested := false
        node.flowCancelled := false
        try node.flowBusy := false
        try node.specialAutoStarted := false
        try node.specialRunning := false
        try node.specialSuppressUntil := 0
        node.lastTrigger := 0
    }
    FlowRunGeneration += 1
    MainFlowHaltedByDisconnect := false
    MainFlowRestartRequested := false
    Running := true
    FlowCycleMode := (GetMainStartNodeId() != 0) || !HasRootStartNode()
    FlowCycleStarted := false
    try runBtn.Text := "Pause Flow"
    try mainGui.Hide()
    SetTimer(ScanRootOCRs, ScanMs)
    SetTimer(ScanRootOCRs, -80)
    SetStatus("Disconnect Route completed. Main/right board restarted from the beginning.")
}

TriggerDisconnectRouteFromCheck(node, reason := "") {
    global DisconnectAutoCheck, DisconnectRecoveryActive, MainFlowHaltedByDisconnect, MainFlowRestartRequested, RestartMainFlowAfterDisconnectRoute
    if !DisconnectAutoCheck
        return false
    if (NodeBoard(node) != "main")
        return false
    if MainFlowRestartRequested
        return true
    MainFlowRestartRequested := true
    RestartMainFlowAfterDisconnectRoute := true
    MainFlowHaltedByDisconnect := true
    CancelAllMainFlowNodesForRestart(node.id)
    ShowDisconnectBoard()
    msg := reason != "" ? reason : (TypeName(node.type) " #" node.id " timed out.")
    SetStatus(msg " Running left Disconnect Route, then restarting main/right board from the beginning.")
    SetDisconnectStatus(msg " Running recovery route...")
    if !DisconnectRecoveryActive
        StartDisconnectRecoveryFlow()
    return true
}

CheckDisconnectRouteTimeout(node, startTick, label := "") {
    global DisconnectAutoCheck
    if !DisconnectAutoCheck
        return false
    try enabled := node.disconnectRouteEnabled
    catch {
        return false
    }
    if !enabled
        return false
    if (NodeBoard(node) != "main")
        return false
    timeoutMs := Round(Max(1, Number(node.disconnectRouteTimeoutSec)) * 1000)
    if ((A_TickCount - startTick) < timeoutMs)
        return false
    if (label = "")
        label := TypeName(node.type) " #" node.id
    return TriggerDisconnectRouteFromCheck(node, label " did not detect within " node.disconnectRouteTimeoutSec "s.")
}

NodeBoard(node) {
    try return node.board
    catch
        return "main"
}

GuiForBoard(board) {
    global mainGui, DisconnectBoardGui
    if (board = "disconnect") {
        EnsureDisconnectBoardGui()
        return DisconnectBoardGui
    }
    return mainGui
}

GuiForNode(node) {
    return GuiForBoard(NodeBoard(node))
}

SharedPortBaseDir() {
    ; Use a shared folder instead of A_Temp. A_Temp can be different between
    ; normal/admin runs, which makes two copies with the same password only see themselves.
    pub := EnvGet("PUBLIC")
    if (pub != "")
        return pub "\Documents\FlowWhiteboard_PortSync"
    return A_AppData "\FlowWhiteboard_PortSync"
}

; -----------------------------
; Connect / Port Sync helpers
; -----------------------------
TogglePortConnect(*) {
    global PortConnectEnabled, PortPassword
    if PortConnectEnabled {
        PortConnectEnabled := false
        PortSetStage("offline")
        SetTimer(PortHeartbeat, 0)
        UpdateConnectVisual()
        SetStatus("Connect disabled.")
        return
    }

    if (Trim(PortPassword) = "") {
        if !EditPortPassword()
            return
    }

    PortConnectEnabled := true
    if !PortUsesRelay()
        EnsurePortDir()
    StartPortHeartbeat()
    UpdateConnectVisual()
    if PortUsesRelay()
        SetStatus("Connect enabled using Cloudflare/HTTP relay. Same-password users should appear within 1-2 seconds.")
    else
        SetStatus("Connect enabled using local same-PC sync. Set a Worker Relay URL for global sync.")
}

ShowPortConnectMenu(*) {
    ; The port itself is hidden/fixed. Password groups users.
    ; For global sync, use a Cloudflare Worker relay URL.
    m := Menu()
    m.Add("Set Password", (*) => EditPortPassword(true))
    m.Add("Set Worker Relay URL", (*) => EditPortRelayUrl(true))
    m.Add("Test Worker Relay", (*) => TestWorkerRelay())
    m.Show()
}

EditPortPassword(showStatus := false) {
    global PortPassword, PortConnectEnabled
    ib := InputBox("Enter the shared port password/group name. Only scripts with the same password sync together.", "Connect Password", "w420 h130", PortPassword)
    if (ib.Result != "OK")
        return false
    PortPassword := Trim(ib.Value)
    if (PortPassword = "") {
        PortConnectEnabled := false
        SetTimer(PortHeartbeat, 0)
        UpdateConnectVisual()
        if showStatus
            SetStatus("Password cleared. Connect disabled.")
        return false
    }
    EnsurePortDir()
    if PortConnectEnabled
        StartPortHeartbeat()
    UpdateConnectVisual()
    if showStatus
        SetStatus("Connect password/group updated. Port is hidden; only the password is used.")
    return true
}

EditPortRelayUrl(showStatus := false) {
    global PortRelayUrl, PortConnectEnabled
    ib := InputBox("Enter your Cloudflare Worker relay URL for global sync, for example:`nhttps://flowwhiteboard-relay.YOURNAME.workers.dev`n`nLeave blank to use local same-PC sync. Do not add /join, /heartbeat, or /peers.", "Worker Relay URL", "w620 h210", PortRelayUrl)
    if (ib.Result != "OK")
        return false
    PortRelayUrl := Trim(ib.Value)
    PortRelayUrl := RTrim(PortRelayUrl, "/")
    if PortConnectEnabled
        StartPortHeartbeat()
    if showStatus {
        if (PortRelayUrl = "")
            SetStatus("Worker Relay URL cleared. Connect uses local same-PC sync.")
        else
            SetStatus("Worker Relay URL set. Connect uses global Cloudflare relay.")
    }
    return true
}

TestWorkerRelay(*) {
    global PortPassword
    if Trim(PortPassword) = "" {
        SetStatus("Set Connect password first.")
        return
    }
    if !PortUsesRelay() {
        SetStatus("Set Worker Relay URL first.")
        return
    }
    resp := FlowRelayHeartbeat("test")
    if (resp != "")
        SetStatus("Worker relay test OK. Connected names should appear top-right.")
    else
        SetStatus("Worker relay test failed. Check Worker URL/password/internet.")
}

PortUsesRelay() {
    global PortRelayUrl
    return (Trim(PortRelayUrl) != "")
}

UpdateConnectVisual() {
    global connectCtrl, PortConnectEnabled, PortPassword, portConnectCheckCtrl, Nodes
    try {
        ; Keep the top control as a settings cog. A dot means Connect/Port Sync is on.
        connectCtrl.Value := PortConnectEnabled ? "⚙●" : "⚙"
        if PortConnectEnabled
            connectCtrl.Opt("c005BFF BackgroundEAF2FF")
        else
            connectCtrl.Opt("c000000 BackgroundFFFFFF")
    }
    try portConnectCheckCtrl.Value := PortConnectEnabled ? 1 : 0
    UpdatePortHostList()
    ; Hide/show [PORT SYNC] labels immediately when Connect toggles.
    try {
        for id, node in Nodes
            UpdateNodeLabel(id)
    }
}

UpdateAllNodeLabels() {
    global Nodes
    if !IsObject(Nodes)
        return
    for nodeId, _ in Nodes
        UpdateNodeLabel(nodeId)
}

StartPortHeartbeat() {
    EnsurePortDisplayName()
    if PortUsesRelay()
        FlowRelayJoin()
    PortHeartbeat()
    SetTimer(PortHeartbeat, 1000)
}

PortHeartbeat(*) {
    global PortConnectEnabled, PortLastStage
    if !PortConnectEnabled
        return
    if (PortLastStage = "")
        PortLastStage := "idle"
    PortWritePeer(PortLastStage)
    UpdatePortHostList()
}

PortCleanup() {
    global PortConnectEnabled
    try PortSetStage("offline")
    try FlowRelayLeave()
    SetTimer(PortHeartbeat, 0)
    PortConnectEnabled := false
    UpdatePortHostList()
}

SanitizePortPassword(pwd) {
    cleaned := RegExReplace(pwd, "[^A-Za-z0-9_\-]", "_")
    if (cleaned = "")
        cleaned := "default"
    return cleaned
}

PortDir() {
    global PortBaseDir, PortPassword
    return PortBaseDir "\" SanitizePortPassword(PortPassword)
}

EnsurePortDir() {
    global PortBaseDir
    try {
        DirCreate(PortBaseDir)
    } catch {
        ; Fallback if Public Documents is blocked for any reason.
        PortBaseDir := A_AppData "\FlowWhiteboard_PortSync"
        try DirCreate(PortBaseDir)
    }
    try DirCreate(PortDir())
}

OnePieceHostNames() {
    return [
        "Luffy", "Zoro", "Nami", "Usopp", "Sanji", "Chopper", "Robin", "Franky", "Brook", "Jinbe",
        "Ace", "Sabo", "Shanks", "Mihawk", "Blackbeard", "Law", "Kid", "Killer", "Rayleigh", "Buggy",
        "Crocodile", "Doflamingo", "Katakuri", "Yamato", "Boa Hancock", "Marco", "Whitebeard", "Kaido", "Big Mom", "Smoker",
        "Tashigi", "Koby", "Garp", "Sengoku", "Aokiji", "Kizaru", "Fujitora", "Akainu", "Roger", "Oden"
    ]
}

EnsurePortDisplayName() {
    global PortDisplayName
    if (PortDisplayName != "")
        return PortDisplayName

    names := OnePieceHostNames()
    used := Map()
    dir := PortDir()
    if DirExist(dir) {
        Loop Files, dir "\peer_*.ini" {
            try nm := IniRead(A_LoopFileFullPath, "Peer", "name", "")
            catch
                nm := ""
            if (nm != "")
                used[nm] := true
        }
    }

    start := Random(1, names.Length)
    Loop names.Length {
        idx := Mod(start + A_Index - 2, names.Length) + 1
        candidate := names[idx]
        if !used.Has(candidate) {
            PortDisplayName := candidate
            return PortDisplayName
        }
    }

    PortDisplayName := names[Random(1, names.Length)]
    return PortDisplayName
}

PositionPortHostList(width := "", height := "") {
    ; Host list is now drawn as a transparent overlay at the screen top-right,
    ; not inside the whiteboard window. Keep the old in-window control hidden.
    global portHostListCtrl
    try portHostListCtrl.Opt("+Hidden")
}

EnsurePortHostOverlay() {
    global portHostOverlayGui, portHostOverlayCtrl
    if IsObject(portHostOverlayGui)
        return

    portHostOverlayGui := Gui("+AlwaysOnTop -Caption +ToolWindow -DPIScale +E0x20")
    portHostOverlayGui.BackColor := "010101"
    portHostOverlayGui.SetFont("s10 cFFFFFF Bold", "Segoe UI")
    portHostOverlayCtrl := portHostOverlayGui.AddText("x0 y0 w220 h160 BackgroundTrans", "")
    portHostOverlayGui.Show("x0 y0 w220 h160 NoActivate Hide")
    try WinSetTransColor("010101", "ahk_id " portHostOverlayGui.Hwnd)
}

HidePortHostOverlay() {
    global portHostOverlayGui, portHostListCtrl
    try portHostListCtrl.Opt("+Hidden")
    if IsObject(portHostOverlayGui)
        try portHostOverlayGui.Hide()
}

ShowPortHostOverlay(text) {
    global portHostOverlayGui, portHostOverlayCtrl
    EnsurePortHostOverlay()

    ; One name per line. No IP, port, password, box, or white background.
    lines := StrSplit(text, "`n")
    lineCount := Max(1, lines.Length)
    panelW := 190
    panelH := (lineCount * 19) + 4
    x := A_ScreenWidth - panelW - 18
    y := 14

    try portHostOverlayCtrl.Value := text
    try portHostOverlayCtrl.Move(0, 0, panelW, panelH)
    try portHostOverlayGui.Show("x" x " y" y " w" panelW " h" panelH " NoActivate")
    try WinSetAlwaysOnTop(1, "ahk_id " portHostOverlayGui.Hwnd)
}

UpdatePortHostList() {
    global PortConnectEnabled, PortPassword, PortDisplayName
    if (!PortConnectEnabled || Trim(PortPassword) = "") {
        HidePortHostOverlay()
        return
    }

    peers := ActivePortPeers()
    text := ""
    seen := Map()

    if (peers.Length = 0) {
        EnsurePortDisplayName()
        text := PortDisplayName
    } else {
        for _, peer in peers {
            nm := peer.name
            if (nm = "")
                nm := "Crewmate"
            shown := nm
            if seen.Has(nm) {
                seen[nm] += 1
                shown := nm " " seen[nm]
            } else {
                seen[nm] := 1
            }
            if (text = "")
                text := shown
            else
                text .= "`n" shown
        }
    }

    ShowPortHostOverlay(text)
}

PortPeerFile() {
    global PortInstanceId
    return PortDir() "\\peer_" PortInstanceId ".ini"
}

PortWritePeer(stage) {
    global PortInstanceId, PortConnectEnabled, PortPassword, PortLastStage, PortDisplayName, PortLastRelayResponse
    if (!PortConnectEnabled || Trim(PortPassword) = "")
        return false
    EnsurePortDisplayName()
    if PortUsesRelay() {
        resp := FlowRelayHeartbeat(stage)
        if (resp != "") {
            PortLastRelayResponse := resp
            PortLastStage := stage
            return true
        }
        return false
    }
    EnsurePortDir()
    file := PortPeerFile()
    try {
        IniWrite(PortInstanceId, file, "Peer", "id")
        IniWrite(PortDisplayName, file, "Peer", "name")
        IniWrite(A_TickCount, file, "Peer", "tick")
        IniWrite(stage, file, "Peer", "stage")
        IniWrite(A_Now, file, "Peer", "time")
        PortLastStage := stage
        return true
    } catch {
        return false
    }
}
PortSetStage(stage) {
    global PortLastStage
    PortLastStage := stage
    PortWritePeer(stage)
}

ActivePortPeers() {
    global PortPeerTimeoutMs, PortLastRelayResponse, PortLastStage
    if PortUsesRelay() {
        if (PortLastRelayResponse = "")
            PortWritePeer(PortLastStage = "" ? "idle" : PortLastStage)
        return FlowRelayParsePeers(PortLastRelayResponse)
    }
    peers := []
    dir := PortDir()
    if !DirExist(dir)
        return peers
    Loop Files, dir "\\peer_*.ini" {
        file := A_LoopFileFullPath
        try tick := Number(IniRead(file, "Peer", "tick", 0))
        catch
            tick := 0
        if (tick <= 0 || A_TickCount - tick > PortPeerTimeoutMs) {
            ; Old peer files are ignored and may be removed.
            try FileDelete(file)
            continue
        }
        try stage := IniRead(file, "Peer", "stage", "")
        catch
            stage := ""
        try pid := IniRead(file, "Peer", "id", A_LoopFileName)
        catch
            pid := A_LoopFileName
        try pname := IniRead(file, "Peer", "name", "")
        catch
            pname := ""
        if (pname = "")
            pname := "Crewmate"
        peers.Push({id: pid, name: pname, file: file, stage: stage, tick: tick})
    }
    return peers
}


; -----------------------------
; Relay HTTP helpers for global Port Sync
; -----------------------------
FlowRelayBaseUrl() {
    global PortRelayUrl
    return RTrim(Trim(PortRelayUrl), "/")
}

FlowRelayPost(path, json) {
    base := FlowRelayBaseUrl()
    if (base = "")
        return ""
    try {
        whr := ComObject("WinHttp.WinHttpRequest.5.1")
        whr.SetTimeouts(2500, 2500, 4500, 4500)
        whr.Open("POST", base path, false)
        whr.SetRequestHeader("Content-Type", "application/json")
        whr.SetRequestHeader("User-Agent", "FlowWhiteboard-AHKv2")
        whr.SetRequestHeader("Connection", "close")
        whr.Send(json)
        if (whr.Status < 200 || whr.Status >= 300)
            return ""
        return whr.ResponseText
    } catch as e {
        SetStatus("Relay connection failed: " e.Message)
        return ""
    }
}

FlowRelayJoin() {
    global PortPassword, PortInstanceId, PortLastRelayResponse
    resp := FlowRelayPost("/join", FlowRelayJson(Map("password", PortPassword, "client_id", PortInstanceId)))
    if (resp != "")
        PortLastRelayResponse := resp
    return resp
}

FlowRelayHeartbeat(stage) {
    global PortPassword, PortInstanceId
    return FlowRelayPost("/heartbeat", FlowRelayJson(Map("password", PortPassword, "client_id", PortInstanceId, "stage", stage)))
}

FlowRelayBarrier(barrier, stage := "") {
    global PortPassword, PortInstanceId, PortLastRelayResponse
    if (stage = "")
        stage := "barrier:" barrier
    resp := FlowRelayPost("/barrier", FlowRelayJson(Map("password", PortPassword, "client_id", PortInstanceId, "barrier", barrier, "stage", stage)))
    if (resp != "")
        PortLastRelayResponse := resp
    return resp
}

RelayJsonBool(json, key) {
    return RegExMatch(json, '"' key '"\s*:\s*true')
}

RelayJsonWaitingCount(json) {
    if RegExMatch(json, '"waiting_count"\s*:\s*([0-9]+)', &m)
        return Number(m[1])
    if RegExMatch(json, '"waiting"\s*:\s*\[([^\]]*)\]', &m) {
        inside := Trim(m[1])
        return inside = "" ? 0 : StrSplit(inside, ",").Length
    }
    return -1
}

FlowRelayLeave() {
    global PortPassword, PortInstanceId
    if !PortUsesRelay()
        return
    FlowRelayPost("/leave", FlowRelayJson(Map("password", PortPassword, "client_id", PortInstanceId)))
}

FlowRelayParsePeers(json) {
    global PortPeerTimeoutMs
    peers := []
    if (json = "")
        return peers
    pos := 1
    ; Server peer objects are like {"name":"Zoro","stage":"idle","age_ms":0}
    ; IMPORTANT: keep age_ms. If someone disconnects mid-loop, the Worker can still
    ; return their stale peer until its own TTL expires. The AHK should ignore peers
    ; older than PortPeerTimeoutMs so remaining clients can continue/re-loop normally.
    while RegExMatch(json, '\{"name":"([^"\\]*(?:\\.[^"\\]*)*)","stage":"([^"\\]*(?:\\.[^"\\]*)*)","age_ms":([0-9]+)\}', &m, pos) {
        nm := FlowRelayJsonUnescape(m[1])
        st := FlowRelayJsonUnescape(m[2])
        ageMs := Number(m[3])
        if (ageMs <= PortPeerTimeoutMs)
            peers.Push({id: nm, name: nm, file: "relay", stage: st, tick: A_TickCount - ageMs, age_ms: ageMs})
        pos := m.Pos + StrLen(m[0])
    }
    return peers
}

FlowRelayJson(value) {
    if value is Map {
        s := "{"
        first := true
        for k, v in value {
            if !first
                s .= ","
            first := false
            s .= FlowRelayJsonEscape(k) ":" FlowRelayJson(v)
        }
        return s "}"
    }
    if value is Array {
        s := "["
        for i, v in value {
            if (i > 1)
                s .= ","
            s .= FlowRelayJson(v)
        }
        return s "]"
    }
    if IsNumber(value)
        return String(value)
    return FlowRelayJsonEscape(String(value))
}

FlowRelayJsonEscape(s) {
    s := StrReplace(s, "\", "\\\")
    s := StrReplace(s, '"', '\"')
    s := StrReplace(s, "`r", "\\r")
    s := StrReplace(s, "`n", "\\n")
    s := StrReplace(s, "`t", "\\t")
    return '"' s '"'
}

FlowRelayJsonUnescape(s) {
    s := StrReplace(s, '\"', '"')
    s := StrReplace(s, "\\n", "`n")
    s := StrReplace(s, "\\r", "`r")
    s := StrReplace(s, "\\t", "`t")
    s := StrReplace(s, "\\\", "\")
    return s
}

IsPortSyncCapable(type) {
    ; Connect / Port Sync is currently only for Auto Wagon Walker.
    return (type = "SPECIAL")
}

ShouldPortSyncNode(node) {
    global PortConnectEnabled, PortPassword
    return (PortConnectEnabled && Trim(PortPassword) != "" && node.syncEnabled && IsPortSyncCapable(node.type))
}

ToggleNodePortSync(id) {
    global Nodes, PortConnectEnabled, PortPassword
    if !Nodes.Has(id)
        return
    node := Nodes[id]
    if !IsPortSyncCapable(node.type) {
        SetStatus("Port sync is currently only available for Auto Wagon Walker.")
        return
    }
    if (!PortConnectEnabled || Trim(PortPassword) = "") {
        SetStatus("Turn Connect on and set a password before enabling Port Sync on boxes.")
        return
    }
    node.syncEnabled := !node.syncEnabled
    UpdateNodeLabel(id)
    if node.syncEnabled
        SetStatus("Port sync enabled on box #" id ". When it finishes, it waits for all connected copies with the same password.")
    else
        SetStatus("Port sync disabled on box #" id ".")
}

BoardSyncKey(node) {
    ; Same board/save across multiple running copies will share the same node IDs.
    return node.type "#" node.id
}

PortBarrierSync(node) {
    global Running, PortSyncSeq
    if !ShouldPortSyncNode(node)
        return true

    key := BoardSyncKey(node)
    PortSyncSeq += 1
    stage := "wait:" key
    PortSetStage(stage)
    SetStatus("Port sync: box #" node.id " finished. Waiting for same-password copies at " key "...")

    start := A_TickCount
    loop {
        if !Running || CancelNodeIfStopped(node)
            return false
        PortWritePeer(stage)
        peers := ActivePortPeers()
        if (peers.Length <= 1)
            break

        allReady := true
        waiting := 0
        for _, peer in peers {
            if (peer.stage != stage) {
                allReady := false
                waiting += 1
            }
        }
        if allReady
            break

        elapsed := Round((A_TickCount - start) / 1000, 1)
        SetStatus("Port sync: " waiting " copy/copies not at box #" node.id " yet. Waiting " elapsed "s...")
        Sleep(250)
    }

    ; Move away from the wait stage immediately after release so the next loop cannot falsely pass
    ; using a stale wait value from the previous cycle.
    PortSetStage("after:" key ":" PortSyncSeq)
    SetStatus("Port sync released for box #" node.id ". Continuing together.")
    return true
}

; -----------------------------
; Save / Load board
; -----------------------------
EnsureSavePathForWrite() {
    global SaveFile

    if (Trim(SaveFile) = "")
        SaveFile := A_ScriptDir "\FlowWhiteboard_Save.ini"

    SplitPath(SaveFile, , &saveDir)

    ; If SaveFile somehow became just a filename, put it beside the AHK.
    if (Trim(saveDir) = "") {
        SaveFile := A_ScriptDir "" SaveFile
        SplitPath(SaveFile, , &saveDir)
    }

    ; Fix missing/deleted folder paths instead of throwing:
    ; Save Error (3) The system cannot find the path specified.
    if !DirExist(saveDir) {
        try {
            DirCreate(saveDir)
        } catch {
            SaveFile := A_ScriptDir "\FlowWhiteboard_Save.ini"
            saveDir := A_ScriptDir
            if !DirExist(saveDir)
                DirCreate(saveDir)
        }
    }

    return SaveFile
}


SaveProgressStart(title := "Saving whiteboard...", total := 100) {
    global SaveProgressGui, SaveProgressBar, SaveProgressText
    try SaveProgressGui.Destroy()
    SaveProgressGui := Gui("+AlwaysOnTop -Caption +ToolWindow -DPIScale", "Saving")
    SaveProgressGui.BackColor := "FFFFFF"
    SaveProgressGui.SetFont("s9", "Segoe UI")
    SaveProgressGui.AddText("x12 y10 w330 h22 +0x200", title)
    SaveProgressBar := SaveProgressGui.AddProgress("x12 y38 w330 h18 Range0-" total, 0)
    SaveProgressText := SaveProgressGui.AddText("x12 y62 w330 h22 +0x200", "Starting...")
    SaveProgressGui.Show("w354 h94")
    Sleep(0)
}

SaveProgressUpdate(value, msg := "") {
    global SaveProgressBar, SaveProgressText
    try SaveProgressBar.Value := value
    if (msg != "")
        try SaveProgressText.Value := msg
    Sleep(0)
}

SaveProgressClose() {
    global SaveProgressGui
    try SaveProgressGui.Destroy()
}

IniEsc(value) {
    s := String(value)
    s := StrReplace(s, "`r", " ")
    s := StrReplace(s, "`n", " ")
    return s
}

IniWriteLine(fileObj, key, value) {
    fileObj.Write(key "=" IniEsc(value) "`r`n")
}

IniWriteSection(fileObj, section) {
    fileObj.Write("[" section "]`r`n")
}


SaveBoard(showMsg := true) {
    global SaveFile, Nodes, Links, NextNodeId, LoadingBoard, PortRelayUrl, MainStartNodeId, DisconnectStartNodeId
    if LoadingBoard
        return

    SyncActiveOcrRegion()
    SyncActiveSpecialColorRegion()

    tmpFile := ""
    fileObj := ""
    totalSteps := 4 + Nodes.Count + Links.Length

    if showMsg {
        SaveProgressStart("Saving whiteboard to INI...", totalSteps)
        SetStatus("Saving whiteboard... do not load yet.")
    }

    try {
        EnsureSavePathForWrite()
        tmpFile := SaveFile ".saving.tmp"

        if FileExist(tmpFile)
            FileDelete(tmpFile)

        fileObj := FileOpen(tmpFile, "w", "UTF-16")
        if !IsObject(fileObj)
            throw Error("Could not open temp save file.")

        step := 0

        IniWriteSection(fileObj, "Meta")
        IniWriteLine(fileObj, "NextNodeId", NextNodeId)
        IniWriteLine(fileObj, "MainStartNodeId", MainStartNodeId)
        IniWriteLine(fileObj, "DisconnectStartNodeId", DisconnectStartNodeId)
        IniWriteLine(fileObj, "PortRelayUrl", PortRelayUrl)
        fileObj.Write("`r`n")

        ids := ""
        for id, node in Nodes
            ids .= (ids = "" ? "" : ",") id

        IniWriteSection(fileObj, "Nodes")
        IniWriteLine(fileObj, "ids", ids)
        fileObj.Write("`r`n")

        step += 2
        if showMsg
            SaveProgressUpdate(step, "Writing nodes...")

        for id, node in Nodes {
            sec := "Node" id
            IniWriteSection(fileObj, sec)

            for _, pair in [
                ["type", node.type], ["board", NodeBoard(node)], ["x", node.x], ["y", node.y],
                ["w", node.w], ["h", node.h], ["targetText", node.targetText],
                ["ocrFullTextMatch", node.ocrFullTextMatch], ["ocrX", node.ocrX], ["ocrY", node.ocrY],
                ["ocrW", node.ocrW], ["ocrH", node.ocrH], ["ocrUseRel", node.ocrUseRel],
                ["ocrRelX", node.ocrRelX], ["ocrRelY", node.ocrRelY], ["ocrRelW", node.ocrRelW],
                ["ocrRelH", node.ocrRelH], ["ocrPickClientX", node.ocrPickClientX],
                ["ocrPickClientY", node.ocrPickClientY], ["ocrPickClientW", node.ocrPickClientW],
                ["ocrPickClientH", node.ocrPickClientH], ["colorX", node.colorX], ["colorY", node.colorY],
                ["colorRelX", node.colorRelX], ["colorRelY", node.colorRelY], ["colorUseRel", node.colorUseRel],
                ["colorPickClientX", node.colorPickClientX], ["colorPickClientY", node.colorPickClientY],
                ["colorPickClientW", node.colorPickClientW], ["colorPickClientH", node.colorPickClientH],
                ["colorHex", node.colorHex], ["tolerance", node.tolerance], ["failCheckMode", node.failCheckMode],
                ["failCheckLimit", node.failCheckLimit], ["failCheckSeconds", node.failCheckSeconds],
                ["disconnectRouteEnabled", node.disconnectRouteEnabled], ["disconnectRouteTimeoutSec", node.disconnectRouteTimeoutSec],
                ["continueUntilNotFound", node.continueUntilNotFound], ["syncEnabled", node.syncEnabled],
                ["seconds", node.seconds], ["scrollAmount", node.scrollAmount], ["scrollDelayMs", node.scrollDelayMs],
                ["keyName", node.keyName], ["keyCount", node.keyCount], ["keyDelayMs", node.keyDelayMs],
                ["keyPressMs", node.keyPressMs], ["joinInput", node.joinInput], ["joinPlaceId", node.joinPlaceId],
                ["joinCodeType", node.joinCodeType], ["joinServerCode", node.joinServerCode], ["joinCloseFirst", node.joinCloseFirst],
                ["clickX", node.clickX], ["clickY", node.clickY], ["clickRelX", node.clickRelX], ["clickRelY", node.clickRelY],
                ["clickUseRel", node.clickUseRel], ["clickPickClientX", node.clickPickClientX],
                ["clickPickClientY", node.clickPickClientY], ["clickPickClientW", node.clickPickClientW],
                ["clickPickClientH", node.clickPickClientH], ["cameraStartX", node.cameraStartX],
                ["cameraStartY", node.cameraStartY], ["cameraEndX", node.cameraEndX], ["cameraEndY", node.cameraEndY],
                ["cameraDragMs", node.cameraDragMs], ["specialColor2Hex", node.specialColor2Hex],
                ["specialDelay", node.specialDelay], ["specialRegionX", node.specialRegionX],
                ["specialRegionY", node.specialRegionY], ["specialRegionW", node.specialRegionW],
                ["specialRegionH", node.specialRegionH], ["specialRegionUseRel", node.specialRegionUseRel],
                ["specialRegionRelX", node.specialRegionRelX], ["specialRegionRelY", node.specialRegionRelY],
                ["specialRegionRelW", node.specialRegionRelW], ["specialRegionRelH", node.specialRegionRelH],
                ["specialRegionPickClientX", node.specialRegionPickClientX], ["specialRegionPickClientY", node.specialRegionPickClientY],
                ["specialRegionPickClientW", node.specialRegionPickClientW], ["specialRegionPickClientH", node.specialRegionPickClientH]
            ] {
                try IniWriteLine(fileObj, pair[1], pair[2])
            }

            try IniWriteLine(fileObj, "resizeClientW", node.resizeClientW)
            try IniWriteLine(fileObj, "resizeClientH", node.resizeClientH)

            fileObj.Write("`r`n")
            step += 1
            if (showMsg && Mod(step, 3) = 0)
                SaveProgressUpdate(step, "Saving node " id " / " Nodes.Count "...")
        }

        IniWriteSection(fileObj, "Links")
        IniWriteLine(fileObj, "count", Links.Length)
        fileObj.Write("`r`n")

        for idx, link in Links {
            sec := "Link" idx
            IniWriteSection(fileObj, sec)
            IniWriteLine(fileObj, "fromId", link.fromId)
            IniWriteLine(fileObj, "fromSide", link.fromSide)
            IniWriteLine(fileObj, "toId", link.toId)
            IniWriteLine(fileObj, "toSide", link.toSide)
            IniWriteLine(fileObj, "kind", link.kind)
            IniWriteLine(fileObj, "isLoop", link.isLoop)
            try IniWriteLine(fileObj, "board", link.board)
            try IniWriteLine(fileObj, "triggerMode", link.triggerMode)
            try IniWriteLine(fileObj, "triggerCount", link.triggerCount)
            try IniWriteLine(fileObj, "triggerSeconds", link.triggerSeconds)
            try IniWriteLine(fileObj, "stopSiblingFailTargets", link.stopSiblingFailTargets)
            fileObj.Write("`r`n")

            step += 1
            if (showMsg && Mod(idx, 5) = 0)
                SaveProgressUpdate(step, "Saving link " idx " / " Links.Length "...")
        }

        if showMsg
            SaveProgressUpdate(totalSteps - 1, "Flushing file to disk...")

        fileObj.Close()
        fileObj := ""

        if !FileExist(tmpFile)
            throw Error("Temp save file was not created.")

        tmpSize := FileGetSize(tmpFile)
        if (tmpSize <= 0)
            throw Error("Temp save file is empty.")

        if FileExist(SaveFile)
            FileDelete(SaveFile)
        FileMove(tmpFile, SaveFile, true)

        finalSize := FileGetSize(SaveFile)
        if (finalSize <= 0)
            throw Error("Final save file was not written.")

        SaveAppConfig()

        if showMsg {
            SaveProgressClose()
            SetStatus("Saved whiteboard fully to " SaveFile " (" finalSize " bytes).")
        }
    } catch as e {
        try {
            if IsObject(fileObj)
                fileObj.Close()
        }
        try {
            if (tmpFile != "" && FileExist(tmpFile))
                FileDelete(tmpFile)
        }
        if showMsg {
            SaveProgressClose()
            MsgBox("Save failed:`n`n" e.Message, "Save Error")
            SetStatus("Save failed: " e.Message)
        }
    }
}


LoadBoard(showMsg := true, pickFile := false) {
    global SaveFile, Nodes, Links, NextNodeId, LoadingBoard, PortRelayUrl, MainStartNodeId, DisconnectStartNodeId

    if pickFile {
        startDir := A_ScriptDir
        try {
            SplitPath(SaveFile, , &startDir)
            if (startDir = "")
                startDir := A_ScriptDir
        }
        selectedFile := FileSelect(1, startDir, "Load FlowWhiteboard Save", "INI Files (*.ini)")
        if (selectedFile = "") {
            if showMsg
                SetStatus("Load cancelled.")
            return false
        }
        SaveFile := selectedFile
        SaveAppConfig()
    }

    if !FileExist(SaveFile) {
        if showMsg
            SetStatus("No save file found yet. Press Save after building your board.")
        return false
    }

    LoadingBoard := true
    try {
        ClearBoard()
        NextNodeId := 0
        MainStartNodeId := Round(Number(IniRead(SaveFile, "Meta", "MainStartNodeId", 0)))
        DisconnectStartNodeId := Round(Number(IniRead(SaveFile, "Meta", "DisconnectStartNodeId", 0)))
        try PortRelayUrl := IniRead(SaveFile, "Meta", "PortRelayUrl", PortRelayUrl)
        idsRaw := IniRead(SaveFile, "Nodes", "ids", "")
        if (Trim(idsRaw) != "") {
            for _, idText in StrSplit(idsRaw, ",") {
                id := Round(Number(Trim(idText)))
                if (id <= 0)
                    continue
                sec := "Node" id
                type := IniRead(SaveFile, sec, "type", "")
                if (type = "")
                    continue
                board := IniRead(SaveFile, sec, "board", "main")
                x := IniRead(SaveFile, sec, "x", 200)
                y := IniRead(SaveFile, sec, "y", 80)
                newId := AddNode(type, x, y, id, true, board)
                node := Nodes[newId]
                node.w := Round(Number(IniRead(SaveFile, sec, "w", node.w)))
                node.h := Round(Number(IniRead(SaveFile, sec, "h", node.h)))
                node.targetText := IniRead(SaveFile, sec, "targetText", "")
                node.ocrFullTextMatch := Round(Number(IniRead(SaveFile, sec, "ocrFullTextMatch", node.ocrFullTextMatch))) ? 1 : 0
                node.ocrX := Round(Number(IniRead(SaveFile, sec, "ocrX", node.ocrX)))
                node.ocrY := Round(Number(IniRead(SaveFile, sec, "ocrY", node.ocrY)))
                node.ocrW := Round(Number(IniRead(SaveFile, sec, "ocrW", node.ocrW)))
                node.ocrH := Round(Number(IniRead(SaveFile, sec, "ocrH", node.ocrH)))
                node.ocrUseRel := Round(Number(IniRead(SaveFile, sec, "ocrUseRel", 0)))
                node.ocrRelX := IniRead(SaveFile, sec, "ocrRelX", "")
                node.ocrRelY := IniRead(SaveFile, sec, "ocrRelY", "")
                node.ocrRelW := IniRead(SaveFile, sec, "ocrRelW", "")
                node.ocrRelH := IniRead(SaveFile, sec, "ocrRelH", "")
                node.ocrPickClientX := IniRead(SaveFile, sec, "ocrPickClientX", "")
                node.ocrPickClientY := IniRead(SaveFile, sec, "ocrPickClientY", "")
                node.ocrPickClientW := IniRead(SaveFile, sec, "ocrPickClientW", "")
                node.ocrPickClientH := IniRead(SaveFile, sec, "ocrPickClientH", "")
                node.colorX := IniRead(SaveFile, sec, "colorX", "")
                node.colorY := IniRead(SaveFile, sec, "colorY", "")
                node.colorRelX := IniRead(SaveFile, sec, "colorRelX", "")
                node.colorRelY := IniRead(SaveFile, sec, "colorRelY", "")
                node.colorUseRel := Round(Number(IniRead(SaveFile, sec, "colorUseRel", 0)))
                node.colorPickClientX := IniRead(SaveFile, sec, "colorPickClientX", "")
                node.colorPickClientY := IniRead(SaveFile, sec, "colorPickClientY", "")
                node.colorPickClientW := IniRead(SaveFile, sec, "colorPickClientW", "")
                node.colorPickClientH := IniRead(SaveFile, sec, "colorPickClientH", "")
                node.colorHex := IniRead(SaveFile, sec, "colorHex", node.colorHex)
                node.tolerance := Round(Number(IniRead(SaveFile, sec, "tolerance", node.tolerance)))
                node.failCheckMode := IniRead(SaveFile, sec, "failCheckMode", node.failCheckMode)
                if (node.failCheckMode != "seconds")
                    node.failCheckMode := "count"
                node.failCheckLimit := Round(Number(IniRead(SaveFile, sec, "failCheckLimit", node.failCheckLimit)))
                if (node.failCheckLimit < 1)
                    node.failCheckLimit := 1
                node.failCheckSeconds := Number(IniRead(SaveFile, sec, "failCheckSeconds", node.failCheckSeconds))
                if (node.failCheckSeconds < 1)
                    node.failCheckSeconds := 1
                node.disconnectRouteEnabled := Round(Number(IniRead(SaveFile, sec, "disconnectRouteEnabled", node.disconnectRouteEnabled)))
                node.disconnectRouteTimeoutSec := Number(IniRead(SaveFile, sec, "disconnectRouteTimeoutSec", node.disconnectRouteTimeoutSec))
                if (node.disconnectRouteTimeoutSec < 1)
                    node.disconnectRouteTimeoutSec := 1
                node.continueUntilNotFound := Round(Number(IniRead(SaveFile, sec, "continueUntilNotFound", node.continueUntilNotFound))) ? 1 : 0
                node.syncEnabled := Round(Number(IniRead(SaveFile, sec, "syncEnabled", node.syncEnabled)))
                node.seconds := Number(IniRead(SaveFile, sec, "seconds", node.seconds))
                node.resizeClientW := Round(Number(IniRead(SaveFile, sec, "resizeClientW", node.resizeClientW)))
                node.resizeClientH := Round(Number(IniRead(SaveFile, sec, "resizeClientH", node.resizeClientH)))
                if (node.resizeClientW < 320)
                    node.resizeClientW := 1280
                if (node.resizeClientH < 240)
                    node.resizeClientH := 720
                node.scrollAmount := Round(Number(IniRead(SaveFile, sec, "scrollAmount", node.scrollAmount)))
                node.scrollDelayMs := Round(Number(IniRead(SaveFile, sec, "scrollDelayMs", node.scrollDelayMs)))
                if (node.scrollDelayMs < 0)
                    node.scrollDelayMs := 0
                if (node.scrollDelayMs > 10000)
                    node.scrollDelayMs := 10000
                node.keyName := IniRead(SaveFile, sec, "keyName", node.keyName)
                node.keyCount := Round(Number(IniRead(SaveFile, sec, "keyCount", node.keyCount)))
                node.keyDelayMs := Round(Number(IniRead(SaveFile, sec, "keyDelayMs", node.keyDelayMs)))
                node.keyPressMs := Round(Number(IniRead(SaveFile, sec, "keyPressMs", node.keyPressMs)))
                node.joinInput := IniRead(SaveFile, sec, "joinInput", node.joinInput)
                node.joinPlaceId := IniRead(SaveFile, sec, "joinPlaceId", node.joinPlaceId)
                node.joinCodeType := IniRead(SaveFile, sec, "joinCodeType", node.joinCodeType)
                if (node.joinCodeType != "LinkCode" && node.joinCodeType != "ShareCode" && node.joinCodeType != "CustomDeeplink")
                    node.joinCodeType := "None"
                node.joinServerCode := IniRead(SaveFile, sec, "joinServerCode", node.joinServerCode)
                node.joinCloseFirst := Round(Number(IniRead(SaveFile, sec, "joinCloseFirst", node.joinCloseFirst)))
                node.clickX := IniRead(SaveFile, sec, "clickX", "")
                node.clickY := IniRead(SaveFile, sec, "clickY", "")
                node.clickRelX := IniRead(SaveFile, sec, "clickRelX", "")
                node.clickRelY := IniRead(SaveFile, sec, "clickRelY", "")
                node.clickUseRel := Round(Number(IniRead(SaveFile, sec, "clickUseRel", 0)))
                node.clickPickClientX := IniRead(SaveFile, sec, "clickPickClientX", "")
                node.clickPickClientY := IniRead(SaveFile, sec, "clickPickClientY", "")
                node.clickPickClientW := IniRead(SaveFile, sec, "clickPickClientW", "")
                node.clickPickClientH := IniRead(SaveFile, sec, "clickPickClientH", "")
                node.cameraStartX := IniRead(SaveFile, sec, "cameraStartX", node.cameraStartX)
                node.cameraStartY := IniRead(SaveFile, sec, "cameraStartY", node.cameraStartY)
                node.cameraEndX := IniRead(SaveFile, sec, "cameraEndX", node.cameraEndX)
                node.cameraEndY := IniRead(SaveFile, sec, "cameraEndY", node.cameraEndY)
                node.cameraDragMs := Round(Number(IniRead(SaveFile, sec, "cameraDragMs", node.cameraDragMs)))
                if (node.cameraDragMs < 1)
                    node.cameraDragMs := 220
                node.specialColor2Hex := IniRead(SaveFile, sec, "specialColor2Hex", node.specialColor2Hex)
                node.specialDelay := Number(IniRead(SaveFile, sec, "specialDelay", node.specialDelay))
                node.specialRegionX := Round(Number(IniRead(SaveFile, sec, "specialRegionX", node.specialRegionX)))
                node.specialRegionY := Round(Number(IniRead(SaveFile, sec, "specialRegionY", node.specialRegionY)))
                node.specialRegionW := Round(Number(IniRead(SaveFile, sec, "specialRegionW", node.specialRegionW)))
                node.specialRegionH := Round(Number(IniRead(SaveFile, sec, "specialRegionH", node.specialRegionH)))
                node.specialRegionUseRel := Round(Number(IniRead(SaveFile, sec, "specialRegionUseRel", 0)))
                node.specialRegionRelX := IniRead(SaveFile, sec, "specialRegionRelX", "")
                node.specialRegionRelY := IniRead(SaveFile, sec, "specialRegionRelY", "")
                node.specialRegionRelW := IniRead(SaveFile, sec, "specialRegionRelW", "")
                node.specialRegionRelH := IniRead(SaveFile, sec, "specialRegionRelH", "")
                node.specialRegionPickClientX := IniRead(SaveFile, sec, "specialRegionPickClientX", "")
                node.specialRegionPickClientY := IniRead(SaveFile, sec, "specialRegionPickClientY", "")
                node.specialRegionPickClientW := IniRead(SaveFile, sec, "specialRegionPickClientW", "")
                node.specialRegionPickClientH := IniRead(SaveFile, sec, "specialRegionPickClientH", "")
                MoveNode(newId, node.x, node.y)
                UpdateNodeLabel(newId)
            }
        }

        linkCount := Round(Number(IniRead(SaveFile, "Links", "count", 0)))
        Loop linkCount {
            sec := "Link" A_Index
            fromId := Round(Number(IniRead(SaveFile, sec, "fromId", 0)))
            toId := Round(Number(IniRead(SaveFile, sec, "toId", 0)))
            fromSide := IniRead(SaveFile, sec, "fromSide", "right")
            toSide := IniRead(SaveFile, sec, "toSide", "left")
            kind := IniRead(SaveFile, sec, "kind", "normal")
            isLoop := Round(Number(IniRead(SaveFile, sec, "isLoop", 0)))
            board := IniRead(SaveFile, sec, "board", "")
            if (kind != "fail" && kind != "break")
                kind := "normal"
            if (Nodes.Has(fromId) && Nodes.Has(toId)) {
                link := LinkData(fromId, fromSide, toId, toSide, kind, isLoop)
                if (board = "")
                    board := NodeBoard(Nodes[fromId])
                link.board := board
                link.triggerMode := IniRead(SaveFile, sec, "triggerMode", "node")
                link.triggerMode := NormalizeFailLineMode(link.triggerMode)
                link.triggerCount := Round(Number(IniRead(SaveFile, sec, "triggerCount", 5)))
                if (link.triggerCount < 1)
                    link.triggerCount := 1
                if (link.triggerCount > 999)
                    link.triggerCount := 999
                link.triggerSeconds := Number(IniRead(SaveFile, sec, "triggerSeconds", 5))
                if (link.triggerSeconds < 1)
                    link.triggerSeconds := 1
                if (link.triggerSeconds > 3600)
                    link.triggerSeconds := 3600
                link.stopSiblingFailTargets := IniRead(SaveFile, sec, "stopSiblingFailTargets", "")
                link.ctrls := NewLineControls(8, board)
                Links.Push(link)
            }
        }
        ValidateStartNodes()
        RedrawLinks()
        UpdateAllNodeLabels()
        LoadingBoard := false
        if showMsg
            SetStatus("Loaded whiteboard from " SaveFile)
        else if (Nodes.Count > 0)
            SetStatus("Loaded saved whiteboard.")
        return true
    } catch as e {
        LoadingBoard := false
        if showMsg
            MsgBox("Load failed:`n`n" e.Message, "Load Error")
        return false
    }
}

ClearBoard() {
    global Nodes, Links, HwndToNode, HwndToConnector, NextNodeId, MainStartNodeId, DisconnectStartNodeId, PendingConnector, PendingFailConnector, PendingBreakConnector, DragNodeId, ActiveOCRRegionNodeId, ActiveSpecialColorRegionNodeId
    HideOcrRegion()
    HideSpecialColorRegion(false)
    for _, link in Links
        RetireLinkControls(link)
    DestroyAllKnownLineControls()
    Links := []

    for id, node in Nodes {
        if IsObject(node.bg) {
            try node.bg.Opt("+Hidden")
            try HwndToNode.Delete(node.bg.Hwnd)
        }
        try node.ctrl.Opt("+Hidden")
        try HwndToNode.Delete(node.ctrl.Hwnd)
        for _, c in node.connectors {
            try c.Opt("+Hidden")
            try HwndToConnector.Delete(c.Hwnd)
        }
        for _, c in node.failConnectors {
            try c.Opt("+Hidden")
            try HwndToConnector.Delete(c.Hwnd)
        }
        for _, c in node.breakConnectors {
            try c.Opt("+Hidden")
            try HwndToConnector.Delete(c.Hwnd)
        }
    }
    Nodes := Map()
    HwndToNode := Map()
    HwndToConnector := Map()
    NextNodeId := 0
    MainStartNodeId := 0
    DisconnectStartNodeId := 0
    PendingConnector := ""
    PendingFailConnector := ""
    PendingBreakConnector := ""
    DragNodeId := 0
    ActiveOCRRegionNodeId := 0
    ActiveSpecialColorRegionNodeId := 0
}

; -----------------------------
; OCR region overlay
; -----------------------------
CreateOcrRegionGui() {
    global ocrRegionGui, OcrRegionVisible
    ocrRegionGui := Gui("+AlwaysOnTop -Caption +ToolWindow +Resize -DPIScale")
    ocrRegionGui.BackColor := "00FF00"
    ocrRegionGui.Show("x500 y140 w420 h160 NoActivate")
    WinSetTransparent(50, "ahk_id " ocrRegionGui.Hwnd)
    ocrRegionGui.Hide()
    OcrRegionVisible := false
}

CreateOcrTestGui() {
    global ocrTestGui, ocrTestBtn, ocrTestText
    ocrTestGui := Gui("+AlwaysOnTop -Caption +ToolWindow -DPIScale")
    ocrTestGui.BackColor := "202020"
    ocrTestGui.SetFont("s9 cFFFFFF", "Segoe UI")
    ocrTestBtn := ocrTestGui.AddButton("x6 y4 w70 h24", "Start")
    ocrTestBtn.OnEvent("Click", (*) => TestActiveOcrRegion())
    ocrTestText := ocrTestGui.AddText("x82 y8 w500 h20 cFFFFFF", "Saw: (press Start)")
    ocrTestGui.Show("x500 y100 w590 h34 NoActivate")
    ocrTestGui.Hide()
}

PositionOcrTestGui() {
    global ocrRegionGui, ocrTestGui, OcrRegionVisible
    if (!OcrRegionVisible || !IsObject(ocrTestGui))
        return
    try {
        WinGetPos(&x, &y, &w, &h, "ahk_id " ocrRegionGui.Hwnd)
        tw := Max(360, w)
        ty := y - 40
        if (ty < 0)
            ty := y + h + 6
        ocrTestGui.Show("x" x " y" ty " w" tw " h34 NoActivate")
    }
}

ShowOcrTestOverlayForNode(id) {
    global Nodes, ocrTestGui, ocrTestText
    if !Nodes.Has(id)
        return
    node := Nodes[id]
    display := node.lastOCRText != "" ? OcrDisplayText(node.lastOCRText, 70) : "(press Start)"
    try ocrTestText.Value := "Saw: " display
    PositionOcrTestGui()
}

HideOcrTestOverlay() {
    global ocrTestGui
    try ocrTestGui.Hide()
}

TestActiveOcrRegion(*) {
    global ActiveOCRRegionNodeId
    if (!ActiveOCRRegionNodeId) {
        SetStatus("Right-click an OCR box first, then choose Edit OCR Search Box Location.")
        return
    }
    TestOCRNodeNow(ActiveOCRRegionNodeId)
}

TestOCRNodeNow(id) {
    global Nodes, ocrTestText
    if !Nodes.Has(id)
        return
    node := Nodes[id]
    SetStatus("Testing OCR #" id "...")
    try {
        text := ReadOCRNodeText(node)
        node.lastOCRText := text
        display := OcrDisplayText(text, 95)
        try ocrTestText.Value := "Saw: " display
        SetStatus("OCR #" id " saw: " display)
    } catch as e {
        try ocrTestText.Value := "Saw: OCR error"
        SetStatus("OCR #" id " error: " Shorten(e.Message, 90))
    }
}

TestOCRClickNodeNow(id) {
    global Nodes, ocrTestText
    if !Nodes.Has(id)
        return
    node := Nodes[id]
    SetStatus("Testing Text Click #" id "...")
    if FindOCRTextLocationInNode(node, &text, &fx, &fy, &matchText) {
        node.lastOCRText := text
        try ocrTestText.Value := "Saw: " OcrDisplayText(text, 85)
        ShowSpecialMarker(fx, fy)
        SetStatus("Text Click #" id " found '" matchText "' at " fx "," fy ".")
    } else {
        node.lastOCRText := text
        try ocrTestText.Value := "Saw: " OcrDisplayText(text, 85)
        SetStatus("Text Click #" id " did not find target. Saw: " OcrDisplayText(text, 80))
    }
}


; -----------------------------
; Dynamic Roblox-relative region helpers
; -----------------------------
Pct6(value) {
    return Format("{:.6f}", Number(value))
}

ClampNumber(value, lo, hi) {
    value := Number(value)
    if (value < lo)
        return lo
    if (value > hi)
        return hi
    return value
}

FirstPositiveNumber(values*) {
    for _, item in values {
        try {
            v := Number(item)
        } catch {
            continue
        }
        if (v > 20)
            return v
    }
    return 0
}

InferSavedClientW(node) {
    try {
        w := FirstPositiveNumber(node.colorPickClientW, node.clickPickClientW, node.ocrPickClientW, node.specialRegionPickClientW)
    } catch {
        w := 0
    }
    return w > 0 ? w : 1920
}

InferSavedClientH(node) {
    try {
        h := FirstPositiveNumber(node.colorPickClientH, node.clickPickClientH, node.ocrPickClientH, node.specialRegionPickClientH)
    } catch {
        h := 0
    }
    ; Old saves were usually made from a 1920-wide Roblox client with the title bar/client top around y=23.
    ; 1057 keeps old 1080p windowed saves usable on 1440p/fullscreen clients.
    return h > 0 ? h : 1057
}

BackfillOcrRelFromSavedClient(node) {
    if !(node.ocrUseRel)
        return false
    if (node.ocrRelX != "" && node.ocrRelY != "" && node.ocrRelW != "" && node.ocrRelH != "")
        return true
    bw := FirstPositiveNumber(node.ocrPickClientW)
    bh := FirstPositiveNumber(node.ocrPickClientH)
    if (bw <= 0 || bh <= 0)
        return false
    bx := node.ocrPickClientX != "" ? Number(node.ocrPickClientX) : 0
    by := node.ocrPickClientY != "" ? Number(node.ocrPickClientY) : 0
    node.ocrRelX := Pct6((Number(node.ocrX) - bx) / bw)
    node.ocrRelY := Pct6((Number(node.ocrY) - by) / bh)
    node.ocrRelW := Pct6(Number(node.ocrW) / bw)
    node.ocrRelH := Pct6(Number(node.ocrH) / bh)
    return true
}

BackfillSpecialRegionRelFromSavedClient(node) {
    if !(node.specialRegionUseRel)
        return false
    if (node.specialRegionRelX != "" && node.specialRegionRelY != "" && node.specialRegionRelW != "" && node.specialRegionRelH != "")
        return true
    bw := FirstPositiveNumber(node.specialRegionPickClientW)
    bh := FirstPositiveNumber(node.specialRegionPickClientH)
    if (bw <= 0 || bh <= 0)
        return false
    bx := node.specialRegionPickClientX != "" ? Number(node.specialRegionPickClientX) : 0
    by := node.specialRegionPickClientY != "" ? Number(node.specialRegionPickClientY) : 0
    node.specialRegionRelX := Pct6((Number(node.specialRegionX) - bx) / bw)
    node.specialRegionRelY := Pct6((Number(node.specialRegionY) - by) / bh)
    node.specialRegionRelW := Pct6(Number(node.specialRegionW) / bw)
    node.specialRegionRelH := Pct6(Number(node.specialRegionH) / bh)
    return true
}

ResolveScaledClientPoint(relX, relY, baseW, baseH, label, &sx, &sy, &locText) {
    if !GetRobloxClientRect(&cx, &cy, &cw, &ch)
        return false
    rx := Number(relX), ry := Number(relY)
    ; New future saves may use 0..1 percentages. Old saves use raw client pixels. Support both.
    if (Abs(rx) <= 1 && Abs(ry) <= 1) {
        pctX := rx
        pctY := ry
    } else {
        if (baseW <= 0)
            baseW := 1920
        if (baseH <= 0)
            baseH := 1057
        pctX := rx / baseW
        pctY := ry / baseH
    }
    pctX := ClampNumber(pctX, 0, 1)
    pctY := ClampNumber(pctY, 0, 1)
    sx := Round(cx + cw * pctX)
    sy := Round(cy + ch * pctY)
    locText := label " scaled R " Round(pctX * 100, 1) "% ," Round(pctY * 100, 1) "% -> screen " sx "," sy " (client " cw "x" ch ")"
    return true
}

RectInsideRobloxClient(x, y, w, h, &cx, &cy, &cw, &ch) {
    if !GetRobloxClientRect(&cx, &cy, &cw, &ch)
        return false
    tol := 4
    return (x >= cx - tol && y >= cy - tol && (x + w) <= (cx + cw + tol) && (y + h) <= (cy + ch + tol))
}

UpdateOcrRegionRelFromRect(node, x, y, w, h) {
    if !GetRobloxClientRect(&cx, &cy, &cw, &ch)
        return false
    if !RectInsideRobloxClient(x, y, w, h, &cx, &cy, &cw, &ch) {
        node.ocrUseRel := 0
        return false
    }
    node.ocrUseRel := 1
    node.ocrRelX := Pct6((x - cx) / cw)
    node.ocrRelY := Pct6((y - cy) / ch)
    node.ocrRelW := Pct6(w / cw)
    node.ocrRelH := Pct6(h / ch)
    node.ocrPickClientX := cx
    node.ocrPickClientY := cy
    node.ocrPickClientW := cw
    node.ocrPickClientH := ch
    return true
}

ResolveOcrRegion(node, &x, &y, &w, &h, &locText := "") {
    BackfillOcrRelFromSavedClient(node)
    if (node.ocrUseRel && node.ocrRelX != "" && node.ocrRelY != "" && node.ocrRelW != "" && node.ocrRelH != "") {
        if GetRobloxClientRect(&cx, &cy, &cw, &ch) {
            relX := ClampNumber(node.ocrRelX, 0, 1)
            relY := ClampNumber(node.ocrRelY, 0, 1)
            relW := ClampNumber(node.ocrRelW, 0.001, 1)
            relH := ClampNumber(node.ocrRelH, 0.001, 1)
            x := Round(cx + cw * relX)
            y := Round(cy + ch * relY)
            w := Round(cw * relW)
            h := Round(ch * relH)
            if (w < 30)
                w := 30
            if (h < 30)
                h := 30
            if (x < cx)
                x := cx
            if (y < cy)
                y := cy
            if (x + w > cx + cw)
                w := Max(30, (cx + cw) - x)
            if (y + h > cy + ch)
                h := Max(30, (cy + ch) - y)
            node.ocrX := x
            node.ocrY := y
            node.ocrW := w
            node.ocrH := h
            locText := "Roblox-relative OCR " Round(relX * 100) "% ," Round(relY * 100) "% " Round(relW * 100) "%x" Round(relH * 100) "% -> screen " x "," y " " w "x" h
            return true
        }
    }
    x := Round(node.ocrX), y := Round(node.ocrY), w := Round(node.ocrW), h := Round(node.ocrH)
    ; Backward compatibility: old saves only had absolute OCR coordinates.
    ; If the old region is currently inside Roblox, learn its percentages automatically for future resizes.
    if (!node.ocrUseRel)
        UpdateOcrRegionRelFromRect(node, x, y, w, h)
    locText := "absolute OCR screen " x "," y " " w "x" h
    return true
}

UpdateSpecialRegionRelFromRect(node, x, y, w, h) {
    if !GetRobloxClientRect(&cx, &cy, &cw, &ch)
        return false
    if !RectInsideRobloxClient(x, y, w, h, &cx, &cy, &cw, &ch) {
        node.specialRegionUseRel := 0
        return false
    }
    node.specialRegionUseRel := 1
    node.specialRegionRelX := Pct6((x - cx) / cw)
    node.specialRegionRelY := Pct6((y - cy) / ch)
    node.specialRegionRelW := Pct6(w / cw)
    node.specialRegionRelH := Pct6(h / ch)
    node.specialRegionPickClientX := cx
    node.specialRegionPickClientY := cy
    node.specialRegionPickClientW := cw
    node.specialRegionPickClientH := ch
    return true
}

ResolveSpecialRegion(node, &x, &y, &w, &h, &locText := "") {
    BackfillSpecialRegionRelFromSavedClient(node)
    if (node.specialRegionUseRel && node.specialRegionRelX != "" && node.specialRegionRelY != "" && node.specialRegionRelW != "" && node.specialRegionRelH != "") {
        if GetRobloxClientRect(&cx, &cy, &cw, &ch) {
            relX := ClampNumber(node.specialRegionRelX, 0, 1)
            relY := ClampNumber(node.specialRegionRelY, 0, 1)
            relW := ClampNumber(node.specialRegionRelW, 0.001, 1)
            relH := ClampNumber(node.specialRegionRelH, 0.001, 1)
            x := Round(cx + cw * relX)
            y := Round(cy + ch * relY)
            w := Round(cw * relW)
            h := Round(ch * relH)
            if (w < 10)
                w := 10
            if (h < 10)
                h := 10
            if (x < cx)
                x := cx
            if (y < cy)
                y := cy
            if (x + w > cx + cw)
                w := Max(10, (cx + cw) - x)
            if (y + h > cy + ch)
                h := Max(10, (cy + ch) - y)
            node.specialRegionX := x
            node.specialRegionY := y
            node.specialRegionW := w
            node.specialRegionH := h
            locText := "Roblox-relative region " Round(relX * 100) "% ," Round(relY * 100) "% " Round(relW * 100) "%x" Round(relH * 100) "% -> screen " x "," y " " w "x" h
            return true
        }
    }
    x := Round(node.specialRegionX), y := Round(node.specialRegionY), w := Round(node.specialRegionW), h := Round(node.specialRegionH)
    if (!node.specialRegionUseRel)
        UpdateSpecialRegionRelFromRect(node, x, y, w, h)
    locText := "absolute region screen " x "," y " " w "x" h
    return true
}

OcrDisplayText(text, maxLen := 90) {
    cleaned := Trim(RegExReplace(text, "\s+", " "))
    if (cleaned = "")
        cleaned := "(blank)"
    return Shorten(cleaned, maxLen)
}

OcrRegexEscape(text) {
    out := ""
    Loop Parse text {
        ch := A_LoopField
        if InStr("\.^$|?*+()[]{}", ch)
            out .= "\" ch
        else
            out .= ch
    }
    return out
}

OcrTrimWord(text) {
    ; Remove punctuation around a single OCR word so "there," still matches target "there".
    return Trim(RegExReplace(Trim(text), "^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$", ""))
}

OcrTargetIsSingleWord(target) {
    return !RegExMatch(Trim(target), "\s")
}

OcrWordMatchesTarget(wordText, target) {
    word := OcrTrimWord(wordText)
    targetWord := OcrTrimWord(target)
    if (word = "" || targetWord = "")
        return false
    return StrLower(word) = StrLower(targetWord)
}

OcrTextContainsWholeTarget(haystack, target) {
    haystack := Trim(haystack)
    target := Trim(target)
    if (haystack = "" || target = "")
        return false

    ; Build a whole-word / whole-phrase pattern.
    ; Example target "there" will match "there" or "there!", but NOT "the" or "therefore".
    ; Example target "buy order" will match the two full words even if OCR puts punctuation/space between them.
    targetClean := Trim(RegExReplace(target, "\s+", " "))
    parts := StrSplit(targetClean, " ")
    pattern := ""
    for _, part in parts {
        part := OcrTrimWord(part)
        if (part = "")
            continue
        if (pattern != "")
            pattern .= "[^\p{L}\p{N}]+"
        pattern .= OcrRegexEscape(part)
    }
    if (pattern = "")
        return false

    return RegExMatch(haystack, "i)(^|[^\p{L}\p{N}])" pattern "(?=$|[^\p{L}\p{N}])") > 0
}

OcrNodeFullTextMatch(node) {
    return !node.HasProp("ocrFullTextMatch") || node.ocrFullTextMatch
}

OcrTextContainsPartialTarget(haystack, target) {
    haystack := Trim(haystack)
    target := Trim(target)
    if (haystack = "" || target = "")
        return false
    return InStr(haystack, target, false) > 0
}

OcrTextMatchesNode(node, haystack) {
    if OcrNodeFullTextMatch(node)
        return OcrTextContainsWholeTarget(haystack, node.targetText)
    return OcrTextContainsPartialTarget(haystack, node.targetText)
}

OcrWordPartMatchesTarget(wordText, target) {
    word := OcrTrimWord(wordText)
    targetWord := OcrTrimWord(target)
    if (word = "" || targetWord = "")
        return false
    return InStr(word, targetWord, false) > 0
}

OcrMatchModeText(node) {
    return OcrNodeFullTextMatch(node) ? "full text" : "partial text"
}

ReadOCRNodeText(node) {
    result := ReadOCRNodeResult(node)
    return Trim(result.Text)
}

ReadOCRNodeResult(node) {
    global ocrRegionGui, ocrTestGui, OcrRegionVisible, BusyOCR
    if BusyOCR
        throw Error("OCR is already busy")

    BusyOCR := true
    SyncActiveOcrRegion()
    wasVisible := OcrRegionVisible
    result := ""

    try {
        ResolveOcrRegion(node, &x, &y, &w, &h, &regionLoc)
        if (w < 30 || h < 30)
            throw Error("OCR region too small")

        ; Hide green region and the Start/Saw overlay before capture so OCR reads only the game/window behind it.
        if wasVisible {
            try ocrRegionGui.Hide()
            try ocrTestGui.Hide()
        }
        BeginScreenRead()

        result := OCR.FromRect(x, y, w, h, {scale: 2})
        if (Trim(result.Text) = "")
            result := OCR.FromRect(x, y, w, h, {scale: 3})
    } finally {
        EndScreenRead()
        BusyOCR := false
        if wasVisible {
            try ocrRegionGui.Show("NoActivate")
            try PositionOcrTestGui()
        }
    }

    return result
}

FindOCRTextLocationInNode(node, &textOut, &fx, &fy, &matchText) {
    textOut := ""
    fx := 0, fy := 0, matchText := ""
    target := Trim(node.targetText)
    if (target = "")
        return false

    result := ReadOCRNodeResult(node)
    textOut := Trim(result.Text)
    fullMatch := OcrNodeFullTextMatch(node)
    textMatched := OcrTextMatchesNode(node, textOut)

    ; Natro/Descolada-style locator:
    ; Full-text mode uses whole-word/whole-phrase validation.
    ; Partial mode allows substring detection, e.g. target "Sta" can click OCR word "Start".
    if textMatched {
        try {
            found := result.FindString(target, {CaseSense: false, IgnoreLinebreaks: true})
            br := found.BoundingRect
            if (br.w > 0 && br.h > 0) {
                fx := Round(br.x + br.w / 2)
                fy := Round(br.y + br.h / 2)
                matchText := Trim(found.Text)
                if (matchText = "")
                    matchText := target
                return true
            }
        }
    }

    ; Natro macro helper fallback. Natro commonly uses findTextInRect(...)
    ; then clicks searchResult["Word"].BoundingRect.
    if fullMatch {
        try {
            searchResult := findTextInRect(target, result)
            if (searchResult.Has("Word")) {
                word := searchResult["Word"]
                br := word.BoundingRect
                if (br.w > 0 && br.h > 0) {
                    fx := Round(br.x + br.w / 2)
                    fy := Round(br.y + br.h / 2)
                    matchText := Trim(word.Text)
                    if (matchText = "")
                        matchText := target
                    return true
                }
            }
        }
    }

    ; Word fallback.
    ; Full mode: exact whole word. Partial mode: substring inside OCR word.
    try {
        for word in result.Words {
            wordText := Trim(word.Text)
            if (wordText = "")
                continue
            matchedWord := fullMatch ? OcrWordMatchesTarget(wordText, target) : OcrWordPartMatchesTarget(wordText, target)
            if matchedWord {
                fx := Round(word.x + word.w / 2)
                fy := Round(word.y + word.h / 2)
                matchText := wordText
                return true
            }
        }
    }

    ; For phrase targets, or if word boxes failed, click the matching line center.
    try {
        for line in result.Lines {
            lineText := Trim(line.Text)
            if (lineText = "")
                continue
            matchedLine := fullMatch ? OcrTextContainsWholeTarget(lineText, target) : OcrTextContainsPartialTarget(lineText, target)
            if matchedLine {
                fx := Round(line.x + line.w / 2)
                fy := Round(line.y + line.h / 2)
                matchText := lineText
                return true
            }
        }
    }

    ; Last fallback: if OCR result text matches the target but word/line boxes failed,
    ; still click region center, but mark it clearly in the status text.
    if textMatched {
        ResolveOcrRegion(node, &rx, &ry, &rw, &rh, &regionLoc)
        fx := Round(rx + rw / 2)
        fy := Round(ry + rh / 2)
        matchText := target " (region-center fallback)"
        return true
    }

    return false
}

ToggleOcrRegion() {
    global ocrRegionGui, OcrRegionVisible, ocrRegionBtn, ActiveOCRRegionNodeId
    if OcrRegionVisible {
        SyncActiveOcrRegion()
        ocrRegionGui.Hide()
        HideOcrTestOverlay()
        OcrRegionVisible := false
        ocrRegionBtn.Text := "Show OCR Region"
        SetStatus("OCR search region hidden. Its last position is saved to the OCR box.")
        return
    }

    if (!ActiveOCRRegionNodeId) {
        SetStatus("Right-click an OCR box first, then choose Edit OCR Search Box Location.")
        return
    }

    ShowOcrRegionForNode(ActiveOCRRegionNodeId)
}

ShowOcrRegionForNode(id) {
    global Nodes, ocrRegionGui, OcrRegionVisible, ActiveOCRRegionNodeId, ocrRegionBtn
    if !Nodes.Has(id)
        return

    node := Nodes[id]
    ResolveOcrRegion(node, &rx, &ry, &rw, &rh, &regionLoc)
    ActiveOCRRegionNodeId := id
    ocrRegionGui.Show("x" rx " y" ry " w" rw " h" rh " NoActivate")
    WinSetTransparent(50, "ahk_id " ocrRegionGui.Hwnd)
    OcrRegionVisible := true
    ocrRegionBtn.Text := "Hide OCR Region"
    SetStatus("Editing OCR search region for OCR #" id ". Drag inside the green box to move; drag edges/corners to resize. Press Start above it to test what OCR sees.")
    ShowOcrTestOverlayForNode(id)
}

HideOcrRegion(*) {
    global ocrRegionGui, OcrRegionVisible, ocrRegionBtn
    SyncActiveOcrRegion()
    ocrRegionGui.Hide()
    HideOcrTestOverlay()
    OcrRegionVisible := false
    ocrRegionBtn.Text := "Show OCR Region"
    SetStatus("OCR search region hidden and saved.")
}

SyncActiveOcrRegion(*) {
    global ActiveOCRRegionNodeId, OcrRegionVisible, ocrRegionGui, Nodes
    if (!OcrRegionVisible || !ActiveOCRRegionNodeId || !Nodes.Has(ActiveOCRRegionNodeId))
        return

    try {
        WinGetPos(&x, &y, &w, &h, "ahk_id " ocrRegionGui.Hwnd)
        node := Nodes[ActiveOCRRegionNodeId]
        node.ocrX := Round(x)
        node.ocrY := Round(y)
        node.ocrW := Round(w)
        node.ocrH := Round(h)
        UpdateOcrRegionRelFromRect(node, node.ocrX, node.ocrY, node.ocrW, node.ocrH)
        UpdateNodeLabel(ActiveOCRRegionNodeId)
        PositionOcrTestGui()
    }
}


; -----------------------------
; Special Color second-stage region overlay
; -----------------------------
CreateSpecialColorRegionGui() {
    global specialColorRegionGui, SpecialColorRegionVisible
    specialColorRegionGui := Gui("+AlwaysOnTop -Caption +ToolWindow +Resize -DPIScale")
    specialColorRegionGui.BackColor := "00AAFF"
    specialColorRegionGui.Show("x500 y140 w420 h160 NoActivate")
    WinSetTransparent(55, "ahk_id " specialColorRegionGui.Hwnd)
    specialColorRegionGui.Hide()
    SpecialColorRegionVisible := false
}

ShowSpecialColorRegionForNode(id) {
    global Nodes, specialColorRegionGui, SpecialColorRegionVisible, ActiveSpecialColorRegionNodeId
    if !Nodes.Has(id)
        return
    node := Nodes[id]
    ResolveSpecialRegion(node, &rx, &ry, &rw, &rh, &regionLoc)
    ActiveSpecialColorRegionNodeId := id
    specialColorRegionGui.Show("x" rx " y" ry " w" rw " h" rh " NoActivate")
    WinSetTransparent(55, "ahk_id " specialColorRegionGui.Hwnd)
    SpecialColorRegionVisible := true
    SetStatus("Editing Special Color #" id " second-stage region. Drag inside the blue box to move; drag edges/corners to resize.")
}

HideSpecialColorRegion(updateStatus := true) {
    global specialColorRegionGui, SpecialColorRegionVisible
    SyncActiveSpecialColorRegion()
    try specialColorRegionGui.Hide()
    SpecialColorRegionVisible := false
    if updateStatus
        SetStatus("Special Color region hidden and saved.")
}

SyncActiveSpecialColorRegion(*) {
    global ActiveSpecialColorRegionNodeId, SpecialColorRegionVisible, specialColorRegionGui, Nodes
    if (!SpecialColorRegionVisible || !ActiveSpecialColorRegionNodeId || !Nodes.Has(ActiveSpecialColorRegionNodeId))
        return
    try {
        WinGetPos(&x, &y, &w, &h, "ahk_id " specialColorRegionGui.Hwnd)
        node := Nodes[ActiveSpecialColorRegionNodeId]
        node.specialRegionX := Round(x)
        node.specialRegionY := Round(y)
        node.specialRegionW := Round(w)
        node.specialRegionH := Round(h)
        UpdateSpecialRegionRelFromRect(node, node.specialRegionX, node.specialRegionY, node.specialRegionW, node.specialRegionH)
        UpdateNodeLabel(ActiveSpecialColorRegionNodeId)
    }
}

; Allows the green OCR/Special Color region boxes to move/resize like normal frameless windows.
WM_NCHITTEST(wParam, lParam, msg, hwnd) {
    global ocrRegionGui, specialColorRegionGui

    isRegion := false
    try {
        if (IsObject(ocrRegionGui) && hwnd = ocrRegionGui.Hwnd)
            isRegion := true
    }
    try {
        if (IsObject(specialColorRegionGui) && hwnd = specialColorRegionGui.Hwnd)
            isRegion := true
    }
    if !isRegion
        return

    mx := lParam & 0xFFFF
    my := (lParam >> 16) & 0xFFFF
    if (mx >= 0x8000)
        mx -= 0x10000
    if (my >= 0x8000)
        my -= 0x10000

    try WinGetPos(&wx, &wy, &ww, &wh, "ahk_id " hwnd)
    catch
        return 2

    border := 10
    left := mx < wx + border
    right := mx >= wx + ww - border
    top := my < wy + border
    bottom := my >= wy + wh - border

    if (top && left)
        return 13
    if (top && right)
        return 14
    if (bottom && left)
        return 16
    if (bottom && right)
        return 17
    if (left)
        return 10
    if (right)
        return 11
    if (top)
        return 12
    if (bottom)
        return 15
    return 2
}

; -----------------------------
; Nodes and connectors
; -----------------------------
AddNode(type, xOverride := "", yOverride := "", idOverride := 0, silent := false, board := "main") {
    global mainGui, Nodes, HwndToNode, NextNodeId, BoardX, BoardY, NodeW, NodeH

    if (idOverride && idOverride > 0) {
        id := idOverride
        NextNodeId := Max(NextNodeId, id)
    } else {
        NextNodeId += 1
        id := NextNodeId
    }

    if (xOverride != "" && yOverride != "") {
        x := Round(Number(xOverride))
        y := Round(Number(yOverride))
    } else {
        offset := Mod(id * 28, 220)
        if (board = "disconnect") {
            x := 25 + offset
            y := 95 + offset
        } else {
            x := BoardX + 45 + offset
            y := BoardY + 45 + offset
        }
    }

    node := NodeData(id, type, x, y)
    node.board := board
    guiObj := GuiForBoard(board)

    ; Use one solid button as the visible node. This fixes the old cleanup layer bug
    ; where the white background could cover the text after moving boxes.
    ctrl := guiObj.AddButton("x" x " y" y " w" NodeW " h" NodeH, "")
    ctrl.OnEvent("ContextMenu", (*) => ShowNodeMenu(id))
    node.bg := ""
    node.ctrl := ctrl
    Nodes[id] := node
    HwndToNode[ctrl.Hwnd] := id

    CreateConnectors(node)
    UpdateNodeLabel(id)
    if !silent
        SetStatus("Added " TypeName(type) " box #" id (board = "disconnect" ? " to disconnect board" : "") ". Right-click it to edit. Click side dots to connect boxes.")
    return id
}

TypeName(type) {
    switch type {
        case "OCR": return "Text Search"
        case "OCRCLICK": return "Text Click"
        case "COLOR": return "Color Search"
        case "COLORCLIENT": return "Color Search Client"
        case "COLORCLICK": return "Color Click"
        case "SPECIALCOLOR": return "Color Click & Click"
        case "TIMER": return "Timer"
        case "RESIZECLIENT": return "Resize Client"
        case "LEFTCLICK": return "Left Click"
        case "RIGHTCLICK": return "Right Click"
        case "SCROLLUP": return "Scroll Up"
        case "SCROLLDOWN": return "Scroll Down"
        case "KEY": return "Key Press"
        case "JOINPLACE": return "Join Place Deeplink"
        case "CAMROTATE": return "Camera Rotate"
        case "SPECIAL": return "Auto Wagon Walker"
    }
    return type
}

CreateConnectors(node) {
    global HwndToConnector
    guiObj := GuiForNode(node)
    nodeId := node.id
    for _, side in ["top", "right", "bottom", "left"] {
        ; Normal connector dot: visible by default.
        c := guiObj.AddText("x0 y0 w12 h12 +Border +Center +0x100 c000000", "•")
        c.OnEvent("Click", ConnectorClick.Bind(nodeId, side, "normal"))
        node.connectors[side] := c
        HwndToConnector[c.Hwnd] := {id: nodeId, side: side, kind: "normal"}

        ; Fail connector dot: created now, but hidden until this side is used as a fail side.
        fc := guiObj.AddText("x0 y0 w12 h12 +Border +Center +0x100 cCC0000 +Hidden", "•")
        fc.OnEvent("Click", ConnectorClick.Bind(nodeId, side, "fail"))
        node.failConnectors[side] := fc
        HwndToConnector[fc.Hwnd] := {id: nodeId, side: side, kind: "fail"}

        ; Break/stop connector dot: green. Hidden until this side is used as a stop-other-functions side.
        bc := guiObj.AddText("x0 y0 w12 h12 +Border +Center +0x100 c008800 +Hidden", "•")
        bc.OnEvent("Click", ConnectorClick.Bind(nodeId, side, "break"))
        node.breakConnectors[side] := bc
        HwndToConnector[bc.Hwnd] := {id: nodeId, side: side, kind: "break"}
    }
    MoveConnectors(node)
}

MoveConnectors(node) {
    try {
        cx := node.x + node.w//2
        cy := node.y + node.h//2

        MoveSideConnectors(node, "top", cx, node.y, 0, -1)
        MoveSideConnectors(node, "bottom", cx, node.y + node.h, 0, 1)
        MoveSideConnectors(node, "left", node.x, cy, -1, 0)
        MoveSideConnectors(node, "right", node.x + node.w, cy, 1, 0)
    }
}

MoveSideConnectors(node, side, x, y, dx, dy) {
    showFail := ShouldShowFailPort(node.id, side)
    showBreak := ShouldShowBreakPort(node.id, side)

    ; Build the visible port list in stable order. Normal is always shown.
    kinds := ["normal"]
    if showFail
        kinds.Push("fail")
    if showBreak
        kinds.Push("break")

    count := kinds.Length
    for idx, portKind in kinds {
        if (dx != 0) {
            ; left/right side: stack vertically around the side-center.
            px := x - 6
            py := y - 6 + ((idx - (count + 1) / 2) * 14)
        } else {
            ; top/bottom side: stack horizontally around the side-center.
            px := x - 6 + ((idx - (count + 1) / 2) * 14)
            py := y - 6
        }

        switch portKind {
            case "normal":
                node.connectors[side].Move(px, py, 12, 12)
            case "fail":
                node.failConnectors[side].Move(px, py, 12, 12)
                try node.failConnectors[side].Opt("-Hidden")
            case "break":
                node.breakConnectors[side].Move(px, py, 12, 12)
                try node.breakConnectors[side].Opt("-Hidden")
        }
    }

    if !showFail
        try node.failConnectors[side].Opt("+Hidden")
    if !showBreak
        try node.breakConnectors[side].Opt("+Hidden")
}

ShouldShowFailPort(id, side) {
    global Links, PendingFailConnector

    if IsObject(PendingFailConnector) {
        try {
            if (PendingFailConnector.id = id && PendingFailConnector.side = side)
                return true
        }
    }

    for _, link in Links {
        try linkKind := link.kind
        catch
            linkKind := "normal"
        if (linkKind != "fail")
            continue
        if ((link.fromId = id && link.fromSide = side) || (link.toId = id && link.toSide = side))
            return true
    }
    return false
}

ShouldShowBreakPort(id, side) {
    global Links, PendingBreakConnector

    if IsObject(PendingBreakConnector) {
        try {
            if (PendingBreakConnector.id = id && PendingBreakConnector.side = side)
                return true
        }
    }

    for _, link in Links {
        try linkKind := link.kind
        catch
            linkKind := "normal"
        if (linkKind != "break")
            continue
        if ((link.fromId = id && link.fromSide = side) || (link.toId = id && link.toSide = side))
            return true
    }
    return false
}


RefreshFailPorts() {
    global Nodes
    for _, node in Nodes
        MoveConnectors(node)
}

UpdateNodeLabel(id) {
    global Nodes, PortConnectEnabled, PortPassword, MainStartNodeId, DisconnectStartNodeId
    if !Nodes.Has(id)
        return
    node := Nodes[id]

    switch node.type {
        case "OCR":
            target := node.targetText != "" ? node.targetText : "(right-click edit)"
            regionText := (node.ocrUseRel && node.ocrRelX != "") ? ("R " Round(Number(node.ocrRelX) * 100) "%," Round(Number(node.ocrRelY) * 100) "% " Round(Number(node.ocrRelW) * 100) "%x" Round(Number(node.ocrRelH) * 100) "%") : (node.ocrX "," node.ocrY " " node.ocrW "x" node.ocrH)
            mode := OcrNodeFullTextMatch(node) ? "FULL" : "PART"
            label := "Text Search #" id " [" mode "]`nFind: " Shorten(target, 20) "`nRegion: " regionText
        case "OCRCLICK":
            target := node.targetText != "" ? node.targetText : "(right-click edit)"
            regionText := (node.ocrUseRel && node.ocrRelX != "") ? ("R " Round(Number(node.ocrRelX) * 100) "%," Round(Number(node.ocrRelY) * 100) "% " Round(Number(node.ocrRelW) * 100) "%x" Round(Number(node.ocrRelH) * 100) "%") : (node.ocrX "," node.ocrY " " node.ocrW "x" node.ocrH)
            prefix := NodeContinueUntilNotFound(node) ? "[UNTIL GONE] " : ""
            mode := OcrNodeFullTextMatch(node) ? "FULL" : "PART"
            label := prefix "Text Click #" id " [" mode "]`nFind + click: " Shorten(target, 16) "`nRegion: " regionText
        case "COLOR":
            loc := node.colorX != "" ? (node.colorX "," node.colorY) : "set point"
            label := "Color Search #" id "`n" node.colorHex "`nPoint: " loc "`nTol: " node.tolerance
        case "COLORCLIENT":
            label := "Color Search Client #" id "`n" node.colorHex "`nScan: Roblox client`nTol: " node.tolerance
        case "COLORCLICK":
            prefix := NodeContinueUntilNotFound(node) ? "[UNTIL GONE] " : ""
            label := prefix "Color Click #" id "`n" node.colorHex "`nScan client + click`nTol: " node.tolerance
        case "TIMER":
            label := "Timer #" id "`n" node.seconds " sec"
        case "RESIZECLIENT":
            label := "Resize Client #" id "`n" node.resizeClientW "x" node.resizeClientH "`ncentered"
        case "LEFTCLICK":
            if (node.clickUseRel && node.clickRelX != "")
                loc := "R " node.clickRelX "," node.clickRelY
            else
                loc := node.clickX != "" ? (node.clickX "," node.clickY) : "set location"
            label := "Left Click #" id "`n" loc
        case "RIGHTCLICK":
            if (node.clickUseRel && node.clickRelX != "")
                loc := "R " node.clickRelX "," node.clickRelY
            else
                loc := node.clickX != "" ? (node.clickX "," node.clickY) : "set location"
            label := "Right Click #" id "`n" loc
        case "SCROLLUP":
            if (node.clickUseRel && node.clickRelX != "")
                loc := "R " node.clickRelX "," node.clickRelY
            else
                loc := node.clickX != "" ? (node.clickX "," node.clickY) : "set location"
            label := "Scroll Up #" id "`nAmount: " node.scrollAmount "`nDelay: " node.scrollDelayMs "ms`n" loc
        case "SCROLLDOWN":
            if (node.clickUseRel && node.clickRelX != "")
                loc := "R " node.clickRelX "," node.clickRelY
            else
                loc := node.clickX != "" ? (node.clickX "," node.clickY) : "set location"
            label := "Scroll Down #" id "`nAmount: " node.scrollAmount "`nDelay: " node.scrollDelayMs "ms`n" loc
        case "KEY":
            delayText := node.keyCount > 1 ? ("`nDelay: " node.keyDelayMs "ms") : ""
            label := "Key Press #" id "`nKey: " node.keyName " x" node.keyCount "`nHold: " node.keyPressMs "ms" delayText
        case "JOINPLACE":
            label := "Join Place #" id "`n" JoinPlaceLabel(node)
        case "CAMROTATE":
            if (node.cameraStartX != "" && node.cameraEndX != "")
                label := "Camera Rotate #" id "`nStart: " node.cameraStartX "," node.cameraStartY "`nEnd: " node.cameraEndX "," node.cameraEndY "`nDrag: " node.cameraDragMs "ms"
            else
                label := "Camera Rotate #" id "`nRight-click -> Edit Points`nDrag: " node.cameraDragMs "ms"
        case "SPECIAL":
            label := "Auto Wagon Walker #" id "`nColor: " node.colorHex "`nTol: " node.tolerance
        case "SPECIALCOLOR":
            regionText := (node.specialRegionUseRel && node.specialRegionRelX != "") ? ("R " Round(Number(node.specialRegionRelX) * 100) "%," Round(Number(node.specialRegionRelY) * 100) "% " Round(Number(node.specialRegionRelW) * 100) "%x" Round(Number(node.specialRegionRelH) * 100) "%") : (node.specialRegionX "," node.specialRegionY " " node.specialRegionW "x" node.specialRegionH)
            label := "Color Click & Click #" id "`n1: " node.colorHex " -> " node.specialDelay "s`n2: " node.specialColor2Hex "`nRegion: " regionText
        default:
            label := "Node #" id
    }

    try {
        if ((NodeBoard(node) = "main" && MainStartNodeId = id) || (NodeBoard(node) = "disconnect" && DisconnectStartNodeId = id))
            label .= "`n[START]"
    } catch {
    }

    ; Only show the [PORT SYNC] tag while Connect is currently on.
    ; The node setting is still saved, but the visual tag is hidden when disconnected.
    if (PortConnectEnabled && Trim(PortPassword) != "" && IsPortSyncCapable(node.type) && node.syncEnabled)
        label .= "`n[PORT SYNC]"
    try {
        if (HasFailLink(id) && IsFailCheckConfigurable(node.type)) {
            if HasCustomFailLink(id)
                label .= "`n[BREAK " Shorten(FailLineSummary(id), 36) "]"
            else
                label .= "`n[FAIL/BREAK " FailCheckDisplay(node) "]"
        }
    } catch {
    }

    try {
        if (NodeBoard(node) = "main" && node.disconnectRouteEnabled && IsDisconnectRouteCapable(node.type))
            label .= "`n[DISCONNECT ROUTE " node.disconnectRouteTimeoutSec "s]"
    } catch {
    }

    try {
        node.ctrl.Value := label
    } catch {
        try {
            node.ctrl.Text := label
        }
    }
}

Shorten(text, maxLen) {
    if StrLen(text) <= maxLen
        return text
    return SubStr(text, 1, maxLen - 3) "..."
}

; -----------------------------
; Dragging nodes
; -----------------------------
WM_MOUSEMOVE(wParam, lParam, msg, hwnd) {
    global HwndToSearchRow, NodeSearchRowDescs, LastSearchTooltipHwnd, HwndToConnector, LastHoverConnectorHwnd
    if HwndToConnector.Has(hwnd) {
        HighlightConnector(hwnd)
        if (LastSearchTooltipHwnd != 0) {
            HideSearchHover()
            LastSearchTooltipHwnd := 0
        }
        return
    } else if (LastHoverConnectorHwnd != 0) {
        ResetConnectorHighlight()
    }

    if HwndToSearchRow.Has(hwnd) {
        rowIndex := HwndToSearchRow[hwnd]
        desc := ""
        try desc := NodeSearchRowDescs[rowIndex]
        if (desc != "") {
            ShowSearchHover(desc)
            LastSearchTooltipHwnd := hwnd
            return
        }
    }

    if (LastSearchTooltipHwnd != 0) {
        HideSearchHover()
        LastSearchTooltipHwnd := 0
    }
}

HighlightConnector(hwnd) {
    global LastHoverConnectorHwnd
    if (LastHoverConnectorHwnd = hwnd)
        return
    ResetConnectorHighlight()
    LastHoverConnectorHwnd := hwnd
    try {
        c := ConnectorCtrlFromHwnd(hwnd)
        ; Hovering any connector turns it green so it is obvious which port will be used.
        c.Opt("c00AA00 BackgroundDFFFE0")
    }
}

ResetConnectorHighlight() {
    global LastHoverConnectorHwnd, HwndToConnector
    if (LastHoverConnectorHwnd = 0)
        return
    try {
        c := ConnectorCtrlFromHwnd(LastHoverConnectorHwnd)
        info := HwndToConnector[LastHoverConnectorHwnd]
        kind := info.HasOwnProp("kind") ? info.kind : "normal"
        if (kind = "fail")
            c.Opt("cCC0000 BackgroundFFFFFF")
        else if (kind = "break")
            c.Opt("c00AA00 BackgroundFFFFFF")
        else
            c.Opt("c000000 BackgroundFFFFFF")
    }
    LastHoverConnectorHwnd := 0
}

ConnectorCtrlFromHwnd(hwnd) {
    global HwndToConnector, Nodes
    info := HwndToConnector[hwnd]
    kind := info.HasOwnProp("kind") ? info.kind : "normal"
    if (kind = "fail")
        return Nodes[info.id].failConnectors[info.side]
    if (kind = "break")
        return Nodes[info.id].breakConnectors[info.side]
    return Nodes[info.id].connectors[info.side]
}

WM_LBUTTONDOWN(wParam, lParam, msg, hwnd) {
    global HwndToNode, HwndToConnector, HwndToSearchRow, Nodes, DragNodeId, DragOffX, DragOffY, mainGui, nodeSearchEdit
    global BoardX, BoardPanActive, BoardPanLastX, BoardPanLastY, IsWhiteboardMoving

    try {
        if IsObject(nodeSearchEdit) && (hwnd = nodeSearchEdit.Hwnd) {
            ShowNodeSearchList()
            return
        }
    }

    pMain := MouseClientPos(mainGui.Hwnd)

    ; Ctrl + left-drag anywhere on the main whiteboard area pans the main board.
    if (IsCtrlDown() && pMain.x >= BoardX) {
        BoardPanActive := true
        IsWhiteboardMoving := true
        BoardPanLastX := pMain.x
        BoardPanLastY := pMain.y
        DragNodeId := 0
        HideBoardContentsForPan()
        DllCall("SetCapture", "Ptr", mainGui.Hwnd)
        SetTimer(DragMove, 16)
        SetStatus("Board pan mode: board contents hidden while moving. Release mouse to show it again.")
        return 0
    }

    if HwndToConnector.Has(hwnd)
        return

    if HwndToSearchRow.Has(hwnd)
        return

    if !HwndToNode.Has(hwnd)
        return

    id := HwndToNode[hwnd]
    if !Nodes.Has(id)
        return

    node := Nodes[id]
    guiObj := GuiForNode(node)
    p := MouseClientPos(guiObj.Hwnd)
    DragNodeId := id
    IsWhiteboardMoving := true
    DragOffX := p.x - node.x
    DragOffY := p.y - node.y
    DllCall("SetCapture", "Ptr", guiObj.Hwnd)
    SetTimer(DragMove, 16)
}

DragMove(*) {
    global DragNodeId, DragOffX, DragOffY, Nodes, mainGui, BoardX, BoardY
    global BoardPanActive, BoardPanLastX, BoardPanLastY

    if BoardPanActive {
        if !GetKeyState("LButton", "P") {
            StopDragging()
            return
        }
        p := MouseClientPos(mainGui.Hwnd)
        dx := p.x - BoardPanLastX
        dy := p.y - BoardPanLastY
        if (dx != 0 || dy != 0) {
            PanBoard(dx, dy)
            BoardPanLastX := p.x
            BoardPanLastY := p.y
        }
        return
    }

    if (!DragNodeId)
        return

    if !GetKeyState("LButton", "P") {
        StopDragging()
        return
    }

    if !Nodes.Has(DragNodeId) {
        StopDragging()
        return
    }

    node := Nodes[DragNodeId]
    guiObj := GuiForNode(node)
    p := MouseClientPos(guiObj.Hwnd)
    nx := p.x - DragOffX
    ny := p.y - DragOffY

    guiObj.GetPos(,, &gw, &gh)
    if (NodeBoard(node) = "disconnect") {
        nx := Max(10, Min(nx, gw - node.w - 20))
        ny := Max(80, Min(ny, gh - node.h - 20))
    } else {
        nx := Max(BoardX + 10, Min(nx, gw - node.w - 20))
        ny := Max(BoardY + 10, Min(ny, gh - node.h - 20))
    }

    MoveNode(DragNodeId, nx, ny)
}

StopDragging() {
    global DragNodeId, BoardPanActive, IsWhiteboardMoving
    movedNodeId := DragNodeId
    wasPan := BoardPanActive
    wasMoving := (DragNodeId || BoardPanActive || IsWhiteboardMoving)
    DragNodeId := 0
    BoardPanActive := false
    IsWhiteboardMoving := false
    SetTimer(DragMove, 0)
    DllCall("ReleaseCapture")

    ; Box dragging: only smart-redraw the links connected to that specific box.
    ; Board panning: contents were hidden during movement, then restored once here.
    if (wasPan)
        ShowBoardContentsAfterPan()
    else if (movedNodeId)
        RedrawConnectedLinks(movedNodeId, false)
}

IsCtrlDown() {
    return GetKeyState("LControl", "P") || GetKeyState("RControl", "P")
}

PanBoard(dx, dy) {
    global Nodes, BoardPanHidden
    ; While Ctrl-drag panning, keep the board contents hidden and update only
    ; the saved node coordinates. This avoids repainting hundreds of controls/lines
    ; while the mouse is moving. Everything is restored/redrawn on mouse release.
    for _, node in Nodes {
        if (NodeBoard(node) != "main")
            continue
        node.x := Round(node.x + dx)
        node.y := Round(node.y + dy)
    }

    ; Fallback for older state: if contents were not hidden, shift controls too.
    if !BoardPanHidden {
        for _, node in Nodes {
            if (NodeBoard(node) = "main")
                SetNodePositionNoRedraw(node, node.x, node.y)
        }
        ShiftAllLinkSegments(dx, dy, "main")
    }
}

HideBoardContentsForPan() {
    global Nodes, BoardPanHidden
    if BoardPanHidden
        return
    BoardPanHidden := true
    HideAllLinkSegments()
    for _, node in Nodes {
        if (NodeBoard(node) != "main")
            continue
        try node.bg.Opt("+Hidden")
        try node.ctrl.Opt("+Hidden")
        for _, c in node.connectors
            try c.Opt("+Hidden")
        for _, c in node.failConnectors
            try c.Opt("+Hidden")
        for _, c in node.breakConnectors
            try c.Opt("+Hidden")
    }
}

ShowBoardContentsAfterPan() {
    global Nodes, BoardPanHidden
    ; Move controls to their final saved coordinates, show nodes/ports, then do
    ; one full smart redraw. This makes panning much smoother on large boards.
    for _, node in Nodes {
        if (NodeBoard(node) != "main")
            continue
        SetNodePositionNoRedraw(node, node.x, node.y)
        try node.bg.Opt("-Hidden")
        try node.ctrl.Opt("-Hidden")
        for _, c in node.connectors
            try c.Opt("-Hidden")
    }
    RefreshFailPorts()
    RedrawLinks(false)
    BoardPanHidden := false
    ForceBoardRedraw()
}

SetNodePositionNoRedraw(node, x, y) {
    node.x := Round(x)
    node.y := Round(y)
    if IsObject(node.bg) {
        try node.bg.Move(node.x, node.y, node.w, node.h)
        try node.ctrl.Move(node.x + 2, node.y + 2, node.w - 4, node.h - 4)
    } else {
        try node.ctrl.Move(node.x, node.y, node.w, node.h)
    }
    MoveConnectors(node)
}

MoveNode(id, x, y) {
    global Nodes
    if !Nodes.Has(id)
        return
    SetNodePositionNoRedraw(Nodes[id], x, y)
    RequestFastLinkRedrawForNode(id)
}

RequestFastLinkRedrawForNode(id) {
    global LastFastLinkRedrawTick, FastLinkRedrawMs
    now := A_TickCount
    if (now - LastFastLinkRedrawTick < FastLinkRedrawMs)
        return
    LastFastLinkRedrawTick := now
    ; During box dragging, redraw only links connected to the moving box.
    ; This avoids resetting/rebuilding unrelated lines across a crowded board.
    RedrawConnectedLinks(id, true)
}

RequestFastLinkRedraw() {
    global LastFastLinkRedrawTick, FastLinkRedrawMs
    now := A_TickCount
    if (now - LastFastLinkRedrawTick < FastLinkRedrawMs)
        return
    LastFastLinkRedrawTick := now
    RedrawLinks(true)
}

MouseClientPos(hwnd) {
    MouseGetPos(&mx, &my)
    pt := Buffer(8, 0)
    NumPut("Int", mx, pt, 0)
    NumPut("Int", my, pt, 4)
    DllCall("ScreenToClient", "Ptr", hwnd, "Ptr", pt)
    return {x: NumGet(pt, 0, "Int"), y: NumGet(pt, 4, "Int")}
}

; -----------------------------
; Context menus/editing
; -----------------------------
WM_RBUTTONDOWN(wParam, lParam, msg, hwnd) {
    global HwndToNode, HwndToConnector
    if HwndToConnector.Has(hwnd) {
        info := HwndToConnector[hwnd]
        ShowConnectorMenu(info.id, info.side, info.HasOwnProp("kind") ? info.kind : "normal")
        return 0
    }
    if HwndToNode.Has(hwnd) {
        ShowNodeMenu(HwndToNode[hwnd])
        return 0
    }
}

ShowConnectorMenu(id, side, kind := "normal") {
    m := Menu()
    if (kind = "fail") {
        m.Add("Start Fail Line From This Red Port", (*) => StartFailConnector(id, side))
        if (IncomingFailLinksAtConnector(id, side).Length > 0)
            m.Add("Stop break loop for a node", (*) => ShowStopBreakLoopMenu(id, side))
        m.Add("Disconnect Fail Line On This Side", (*) => RemoveLinkAtConnector(id, side, "fail"))
    } else if (kind = "break") {
        m.Add("Start Stop-Other Line From This Green Port", (*) => StartBreakConnector(id, side))
        m.Add("Disconnect Stop-Other Line On This Side", (*) => RemoveLinkAtConnector(id, side, "break"))
    } else {
        m.Add("Add Fail Line", (*) => StartFailConnector(id, side))
        m.Add("Add Stop Other Functions Line", (*) => StartBreakConnector(id, side))
        m.Add("Disconnect Normal Line On This Side", (*) => RemoveLinkAtConnector(id, side, "normal"))
        m.Add("Disconnect Any Line On This Side", (*) => RemoveLinkAtConnector(id, side))
    }
    m.Show()
}

StartFailConnector(id, side) {
    global PendingConnector, PendingFailConnector
    PendingConnector := ""
    PendingFailConnector := {id: id, side: side}
    RefreshFailPorts()
    RedrawLinks()
    SetStatus("Fail connector selected: box #" id " " side ". A red port is now shown on that side. Click any destination side dot to connect a red fail line.")
}


StartBreakConnector(id, side) {
    global PendingConnector, PendingFailConnector, PendingBreakConnector
    PendingConnector := ""
    PendingFailConnector := ""
    PendingBreakConnector := {id: id, side: side}
    RefreshFailPorts()
    RedrawLinks()
    SetStatus("Stop-other connector selected: box #" id " " side ". A green port is now shown on that side. Click the side dot of every parallel function you want this box to stop when it passes. Click the same green port again to finish.")
}

ShowNodeMenu(id) {
    global Nodes, PortConnectEnabled, PortPassword, DisconnectAutoCheck
    if !Nodes.Has(id)
        return
    node := Nodes[id]
    m := Menu()

    switch node.type {
        case "OCR":
            m.Add("Edit OCR Text", (*) => EditOCR(id))
            m.Add(OcrNodeFullTextMatch(node) ? "✓ Detect full text only" : "Detect full text only", (*) => ToggleOCRFullTextMatch(id))
            m.Add("Edit OCR Search Box Location", (*) => ShowOcrRegionForNode(id))
            m.Add("Test OCR Now", (*) => TestOCRNodeNow(id))
            m.Add("Hide OCR Search Box", (*) => HideOcrRegion())
        case "OCRCLICK":
            m.Add("Edit OCR Text", (*) => EditOCR(id))
            m.Add(OcrNodeFullTextMatch(node) ? "✓ Detect full text only" : "Detect full text only", (*) => ToggleOCRFullTextMatch(id))
            m.Add("Edit OCR Search Box Location", (*) => ShowOcrRegionForNode(id))
            m.Add("Test OCR Now", (*) => TestOCRNodeNow(id))
            m.Add("Test OCR + Click Now", (*) => TestOCRClickNodeNow(id))
            m.Add(NodeContinueUntilNotFound(node) ? "Disable Continue until not found" : "Enable Continue until not found", (*) => ToggleContinueUntilNotFound(id))
            m.Add("Hide OCR Search Box", (*) => HideOcrRegion())
        case "COLOR":
            m.Add("Edit Color", (*) => ShowColorEditor(id))
            m.Add("Pick Color + Exact Location", (*) => StartPick("color", id))
            m.Add("Set Tolerance", (*) => EditTolerance(id))
        case "COLORCLIENT":
            m.Add("Edit Color", (*) => ShowColorEditor(id))
            m.Add("Pick Color", (*) => StartPick("color", id))
            m.Add("Set Tolerance", (*) => EditTolerance(id))
        case "COLORCLICK":
            m.Add("Edit Color", (*) => ShowColorEditor(id))
            m.Add("Pick Color", (*) => StartPick("color", id))
            m.Add("Set Tolerance", (*) => EditTolerance(id))
            m.Add(NodeContinueUntilNotFound(node) ? "Disable Continue until not found" : "Enable Continue until not found", (*) => ToggleContinueUntilNotFound(id))
        case "TIMER":
            m.Add("Edit Timer", (*) => EditTimer(id))
        case "RESIZECLIENT":
            m.Add("Edit Resolution", (*) => EditResizeClientResolution(id))
            m.Add("Run Resize Now", (*) => RunResizeClientNow(id))
        case "LEFTCLICK":
            m.Add("Change Location", (*) => StartPick("click", id))
        case "RIGHTCLICK":
            m.Add("Change Location", (*) => StartPick("click", id))
        case "SCROLLUP":
            m.Add("Change Location", (*) => StartPick("click", id))
            m.Add("Set Scroll Amount", (*) => EditScrollAmount(id))
            m.Add("Set Delay Between Scrolls", (*) => EditScrollDelay(id))
        case "SCROLLDOWN":
            m.Add("Change Location", (*) => StartPick("click", id))
            m.Add("Set Scroll Amount", (*) => EditScrollAmount(id))
            m.Add("Set Delay Between Scrolls", (*) => EditScrollDelay(id))
        case "KEY":
            m.Add("Edit Key Press", (*) => EditKeyPress(id))
        case "JOINPLACE":
            m.Add("Edit Join Deeplink", (*) => EditJoinPlace(id))
            m.Add(node.joinCloseFirst ? "Disable Close Roblox First" : "Enable Close Roblox First", (*) => ToggleJoinCloseFirst(id))
            m.Add("Run Join Now", (*) => TestJoinPlaceNow(id))
        case "CAMROTATE":
            m.Add("Edit Points", (*) => StartCameraRotatePointEdit(id))
            m.Add("Set Drag Duration", (*) => EditCameraRotateDuration(id))
            m.Add("Run Camera Rotate Now", (*) => RunCameraRotateNow(id))
        case "SPECIAL":
            m.Add("Pick Wagon Color", (*) => StartPick("specialColor", id))
            m.Add("Set Tolerance", (*) => EditTolerance(id))
            m.Add("Test Color Scan", (*) => TestSpecialColorNode(id))
            m.Add("Run Auto Wagon Walker Now", (*) => RunSpecialFunctionNode(id, false))
        case "SPECIALCOLOR":
            m.Add("Pick First Color - Roblox Client", (*) => StartPick("specialBoxFirstColor", id))
            m.Add("Pick Second Color - Region", (*) => StartPick("specialBoxSecondColor", id))
            m.Add("Set Tolerance", (*) => EditTolerance(id))
            m.Add("Set Delay Before Region Check", (*) => EditSpecialColorDelay(id))
            m.Add("Edit Second Color Region Box", (*) => ShowSpecialColorRegionForNode(id))
            m.Add("Hide Second Color Region Box", (*) => HideSpecialColorRegion())
            m.Add("Test Special Color", (*) => TestSpecialColorNode2(id))
    }

    m.Add()
    if IsStartOnThisFunction(id)
        m.Add("Clear Start on this function", (*) => ClearStartOnThisFunction(id))
    else
        m.Add("Start on this function", (*) => SetStartOnThisFunction(id))

    if (DisconnectAutoCheck && NodeBoard(node) = "main" && IsDisconnectRouteCapable(node.type)) {
        m.Add()
        if node.disconnectRouteEnabled {
            m.Add("Edit Disconnect Route Enabler (" node.disconnectRouteTimeoutSec "s)", (*) => EditDisconnectRouteEnabler(id))
            m.Add("Disable Disconnect Route Enabler", (*) => SetDisconnectRouteEnabler(id, false))
        } else {
            m.Add("Enable Disconnect Route Enabler", (*) => EditDisconnectRouteEnabler(id))
        }
    }

    ; Only show per-box Port Sync options while Connect is on.
    ; When Connect is off, synced boxes keep their saved setting but no port-sync UI is shown.
    if (PortConnectEnabled && Trim(PortPassword) != "" && IsPortSyncCapable(node.type)) {
        m.Add()
        if node.syncEnabled
            m.Add("Disable Port Sync On This Box", (*) => ToggleNodePortSync(id))
        else
            m.Add("Enable Port Sync On This Box", (*) => ToggleNodePortSync(id))
    }

    if (HasFailLink(id) && IsFailCheckConfigurable(node.type)) {
        m.Add()
        m.Add("Set Fail/Break Trigger", (*) => EditFailCheckTrigger(id))
    }

    m.Add()
    m.Add("Delete Box", (*) => DeleteNode(id))
    m.Show()
}


IsStartOnThisFunction(id) {
    global Nodes, MainStartNodeId, DisconnectStartNodeId
    if !Nodes.Has(id)
        return false
    board := NodeBoard(Nodes[id])
    if (board = "disconnect")
        return DisconnectStartNodeId = id
    return MainStartNodeId = id
}

SetStartOnThisFunction(id) {
    global Nodes, MainStartNodeId, DisconnectStartNodeId
    if !Nodes.Has(id)
        return
    board := NodeBoard(Nodes[id])
    if (board = "disconnect") {
        DisconnectStartNodeId := id
        SetStatus("Disconnect recovery board will start on box #" id ".")
        SetDisconnectStatus("Recovery route start set to box #" id ".")
    } else {
        MainStartNodeId := id
        SetStatus("Main/right flow will start on box #" id ".")
    }
    UpdateAllNodeLabels()
    try SaveBoard(false)
}

ClearStartOnThisFunction(id) {
    global MainStartNodeId, DisconnectStartNodeId
    if (MainStartNodeId = id) {
        MainStartNodeId := 0
        SetStatus("Main/right explicit start cleared. Flow will use root boxes again.")
    }
    if (DisconnectStartNodeId = id) {
        DisconnectStartNodeId := 0
        SetStatus("Disconnect recovery explicit start cleared. Recovery will use root boxes again.")
        SetDisconnectStatus("Recovery route start cleared.")
    }
    UpdateAllNodeLabels()
    try SaveBoard(false)
}

ValidateStartNodes() {
    global Nodes, MainStartNodeId, DisconnectStartNodeId
    if (MainStartNodeId && (!Nodes.Has(MainStartNodeId) || NodeBoard(Nodes[MainStartNodeId]) != "main"))
        MainStartNodeId := 0
    if (DisconnectStartNodeId && (!Nodes.Has(DisconnectStartNodeId) || NodeBoard(Nodes[DisconnectStartNodeId]) != "disconnect"))
        DisconnectStartNodeId := 0
}

GetMainStartNodeId() {
    global Nodes, MainStartNodeId
    if (MainStartNodeId && Nodes.Has(MainStartNodeId) && NodeBoard(Nodes[MainStartNodeId]) = "main")
        return MainStartNodeId
    return 0
}

GetDisconnectStartNodeId() {
    global Nodes, DisconnectStartNodeId
    if (DisconnectStartNodeId && Nodes.Has(DisconnectStartNodeId) && NodeBoard(Nodes[DisconnectStartNodeId]) = "disconnect")
        return DisconnectStartNodeId
    return 0
}

IsFailCheckConfigurable(type) {
    return type = "OCR" || type = "OCRCLICK" || type = "COLOR" || type = "COLORCLIENT" || type = "COLORCLICK" || type = "SPECIAL" || type = "SPECIALCOLOR"
}

IsContinueUntilNotFoundCapable(type) {
    return type = "OCRCLICK" || type = "COLORCLICK"
}

NodeContinueUntilNotFound(node) {
    try return Round(Number(node.continueUntilNotFound)) ? true : false
    catch
        return false
}

ToggleOCRFullTextMatch(id) {
    global Nodes
    if !Nodes.Has(id)
        return
    node := Nodes[id]
    if (node.type != "OCR" && node.type != "OCRCLICK")
        return
    node.ocrFullTextMatch := OcrNodeFullTextMatch(node) ? 0 : 1
    UpdateNodeLabel(id)
    try SaveBoard(false)
    if OcrNodeFullTextMatch(node)
        SetStatus(TypeName(node.type) " #" id " now uses FULL text match. Example: Sta will NOT match Start.")
    else
        SetStatus(TypeName(node.type) " #" id " now uses PARTIAL text match. Example: Sta will match Start.")
}

ToggleContinueUntilNotFound(id) {
    global Nodes
    if !Nodes.Has(id)
        return
    node := Nodes[id]
    if !IsContinueUntilNotFoundCapable(node.type)
        return
    node.continueUntilNotFound := NodeContinueUntilNotFound(node) ? 0 : 1
    UpdateNodeLabel(id)
    try SaveBoard(false)
    if node.continueUntilNotFound
        SetStatus(TypeName(node.type) " #" id " will keep clicking until 3 rechecks miss the text/color.")
    else
        SetStatus(TypeName(node.type) " #" id " will click once, then continue normally.")
}


IsDisconnectRouteCapable(type) {
    return type = "OCR" || type = "OCRCLICK" || type = "COLOR" || type = "COLORCLIENT" || type = "COLORCLICK" || type = "SPECIAL" || type = "SPECIALCOLOR"
}

EditDisconnectRouteEnabler(id) {
    global Nodes
    if !Nodes.Has(id)
        return
    node := Nodes[id]
    cur := node.disconnectRouteTimeoutSec
    res := InputBox("If this box does NOT detect its text/color after this many seconds, run the left Disconnect Route, then restart the main/right whiteboard from the beginning.`n`nSeconds:", "Disconnect Route Enabler #" id, "w470 h165", cur)
    if (res.Result != "OK")
        return
    val := Number(Trim(res.Value))
    val := Max(1, Min(3600, val))
    node.disconnectRouteTimeoutSec := val
    node.disconnectRouteEnabled := 1
    UpdateNodeLabel(id)
    SetStatus(TypeName(node.type) " #" id " Disconnect Route Enabler enabled after " val "s.")
}

SetDisconnectRouteEnabler(id, enabled := true) {
    global Nodes
    if !Nodes.Has(id)
        return
    node := Nodes[id]
    node.disconnectRouteEnabled := enabled ? 1 : 0
    UpdateNodeLabel(id)
    SetStatus(TypeName(node.type) " #" id " Disconnect Route Enabler " (enabled ? "enabled" : "disabled") ".")
}

EditOCR(id) {
    global Nodes
    if !Nodes.Has(id)
        return
    node := Nodes[id]
    res := InputBox("Text this OCR box should detect:`n`nExample: Yes", "Edit OCR #" id, "w360 h150", node.targetText)
    if (res.Result = "OK") {
        node.targetText := Trim(res.Value)
        UpdateNodeLabel(id)
        SetStatus("OCR #" id " target set to: " node.targetText)
    }
}


EditResizeClientResolution(id) {
    global Nodes
    if !Nodes.Has(id)
        return
    node := Nodes[id]
    cur := node.resizeClientW "x" node.resizeClientH
    res := InputBox("Roblox CLIENT/game-area resolution:`n`nDefault: 1280x720`nExamples: 1280x720, 1600x900, 1920x1080", "Resize Client #" id, "w430 h170", cur)
    if (res.Result != "OK")
        return
    if !ParseResizeResolution(res.Value, &w, &h) {
        MsgBox("Invalid resolution. Use format like 1280x720.", "Resize Client")
        return
    }
    node.resizeClientW := w
    node.resizeClientH := h
    UpdateNodeLabel(id)
    try SaveBoard(false)
    SetStatus("Resize Client #" id " set to " w "x" h ".")
}

RunResizeClientNow(id) {
    global Nodes
    if !Nodes.Has(id)
        return false
    return DoResizeClient(Nodes[id])
}

ParseResizeResolution(value, &w, &h) {
    s := Trim(String(value))
    s := StrReplace(s, "×", "x")
    s := StrReplace(s, "X", "x")
    if RegExMatch(s, "^\s*(\d+)\s*x\s*(\d+)\s*$", &m) {
        w := Round(Number(m[1]))
        h := Round(Number(m[2]))
        if (w >= 320 && h >= 240 && w <= 7680 && h <= 4320)
            return true
    }
    return false
}

DoResizeClient(node) {
    w := Round(Number(node.resizeClientW))
    h := Round(Number(node.resizeClientH))
    if (w < 320)
        w := 1280
    if (h < 240)
        h := 720
    return ResizeRobloxClientArea(w, h)
}

GetRobloxWindowRect(hwnd, &x, &y, &w, &h) {
    try {
        WinGetPos(&x, &y, &w, &h, "ahk_id " hwnd)
        return (w > 0 && h > 0)
    } catch {
        return false
    }
}

GetMonitorWorkAreaForWindow(hwnd, &left, &top, &right, &bottom) {
    if !GetRobloxWindowRect(hwnd, &wx, &wy, &ww, &wh) {
        MonitorGetWorkArea(1, &left, &top, &right, &bottom)
        return 1
    }

    cx := wx + ww / 2
    cy := wy + wh / 2
    count := MonitorGetCount()
    Loop count {
        MonitorGetWorkArea(A_Index, &l, &t, &r, &b)
        if (cx >= l && cx <= r && cy >= t && cy <= b) {
            left := l, top := t, right := r, bottom := b
            return A_Index
        }
    }

    MonitorGetWorkArea(1, &left, &top, &right, &bottom)
    return 1
}

ResizeRobloxClientArea(targetW := 1280, targetH := 720) {
    hwnd := GetRobloxHwnd()
    if (!hwnd) {
        SetStatus("Resize Client: Roblox window not found.")
        return false
    }

    targetW := Round(Number(targetW))
    targetH := Round(Number(targetH))
    if (targetW < 320)
        targetW := 1280
    if (targetH < 240)
        targetH := 720

    try WinRestore("ahk_id " hwnd)
    Sleep(120)

    Loop 4 {
        if !GetRobloxWindowRect(hwnd, &wx, &wy, &ww, &wh) {
            SetStatus("Resize Client: could not read Roblox window size.")
            return false
        }
        if !GetRobloxClientRect(&cx, &cy, &cw, &ch) {
            SetStatus("Resize Client: could not read Roblox client area.")
            return false
        }

        frameLeft := cx - wx
        frameTop := cy - wy
        frameRight := ww - frameLeft - cw
        frameBottom := wh - frameTop - ch

        outerW := targetW + frameLeft + frameRight
        outerH := targetH + frameTop + frameBottom

        GetMonitorWorkAreaForWindow(hwnd, &ml, &mt, &mr, &mb)
        newX := Round(ml + ((mr - ml) - outerW) / 2)
        newY := Round(mt + ((mb - mt) - outerH) / 2)

        if (newX < ml)
            newX := ml
        if (newY < mt)
            newY := mt

        WinMove(newX, newY, outerW, outerH, "ahk_id " hwnd)
        Sleep(180)

        if GetRobloxClientRect(&cx2, &cy2, &cw2, &ch2) {
            if (Abs(cw2 - targetW) <= 2 && Abs(ch2 - targetH) <= 2) {
                SetStatus("Resize Client: Roblox client centered at " cw2 "x" ch2 ".")
                return true
            }
        }
    }

    if GetRobloxClientRect(&fx, &fy, &fw, &fh) {
        SetStatus("Resize Client: target " targetW "x" targetH ", final client " fw "x" fh ".")
        return true
    }

    SetStatus("Resize Client finished, but final client size could not be verified.")
    return true
}


EditTimer(id) {
    global Nodes
    if !Nodes.Has(id)
        return
    node := Nodes[id]
    res := InputBox("Timer length in seconds:", "Edit Timer #" id, "w260 h120", node.seconds)
    if (res.Result = "OK") {
        val := Number(Trim(res.Value))
        if (val < 0)
            val := 0
        node.seconds := val
        UpdateNodeLabel(id)
        SetStatus("Timer #" id " set to " node.seconds " seconds.")
    }
}

EditScrollAmount(id) {
    global Nodes
    if !Nodes.Has(id)
        return
    node := Nodes[id]
    res := InputBox("Scroll amount / wheel ticks:", "Edit Scroll Amount #" id, "w280 h120", node.scrollAmount)
    if (res.Result = "OK") {
        val := Round(Number(Trim(res.Value)))
        val := Max(1, Min(100, val))
        node.scrollAmount := val
        UpdateNodeLabel(id)
        SetStatus(TypeName(node.type) " #" id " scroll amount set to " val ".")
    }
}

EditScrollDelay(id) {
    global Nodes
    if !Nodes.Has(id)
        return
    node := Nodes[id]
    res := InputBox("Delay between each scroll wheel tick in milliseconds:`n`nUse 0 for no delay. Example: 150", "Edit Scroll Delay #" id, "w360 h150", node.scrollDelayMs)
    if (res.Result = "OK") {
        val := Round(Number(Trim(res.Value)))
        val := Max(0, Min(10000, val))
        node.scrollDelayMs := val
        UpdateNodeLabel(id)
        SetStatus(TypeName(node.type) " #" id " scroll delay set to " val "ms.")
    }
}

EditKeyPress(id) {
    global Nodes
    if !Nodes.Has(id)
        return
    node := Nodes[id]
    keyRes := InputBox("What key should this box press?`nExamples: Space, e, Enter, Left, Right, 1", "Edit Key Press #" id, "w340 h145", node.keyName)
    if (keyRes.Result != "OK")
        return
    countRes := InputBox("How many times should it press the key?", "Edit Key Press #" id, "w280 h120", node.keyCount)
    if (countRes.Result != "OK")
        return
    pressRes := InputBox("How long should the key be held each time? Milliseconds:", "Edit Key Hold #" id, "w330 h130", node.keyPressMs)
    if (pressRes.Result != "OK")
        return
    count := Round(Number(Trim(countRes.Value)))
    count := Max(1, Min(200, count))
    delay := node.keyDelayMs
    if (count > 1) {
        delayRes := InputBox("Delay between each key press in milliseconds:", "Edit Key Delay #" id, "w330 h130", node.keyDelayMs)
        if (delayRes.Result != "OK")
            return
        delay := Round(Number(Trim(delayRes.Value)))
    }
    node.keyName := Trim(keyRes.Value)
    node.keyCount := count
    node.keyPressMs := Max(1, Min(10000, Round(Number(Trim(pressRes.Value)))))
    node.keyDelayMs := Max(0, Min(60000, Round(Number(delay))))
    UpdateNodeLabel(id)
    SetStatus("Key Press #" id " set to " node.keyName " x" node.keyCount ".")
}


StartCameraRotatePointEdit(id) {
    global PendingPick, Nodes, mainGui
    if !Nodes.Has(id)
        return
    ClearCameraPointOverlay()
    PendingPick := {kind: "cameraRotateStart", id: id}
    try mainGui.Hide()
    HideStatusOverlay()
    ToolTip("Middle-click the START point for Camera Rotate #" id ". Esc cancels.")
}

CancelCameraRotatePointEdit(*) {
    global mainGui
    ClearCameraPointOverlay()
    ToolTip()
    try mainGui.Show()
}

RunCameraRotateNow(id) {
    global Nodes
    if !Nodes.Has(id)
        return false
    return DoCameraRotate(Nodes[id])
}

EditCameraRotateDuration(id) {
    global Nodes
    if !Nodes.Has(id)
        return
    node := Nodes[id]
    res := InputBox("Camera drag duration in milliseconds:`n`nLower = faster camera turn. Example: 220", "Camera Rotate Duration #" id, "w390 h145", node.cameraDragMs)
    if (res.Result != "OK")
        return
    val := Round(Number(Trim(res.Value)))
    val := Max(1, Min(5000, val))
    node.cameraDragMs := val
    UpdateNodeLabel(id)
    try SaveBoard(false)
    SetStatus("Camera Rotate #" id " drag duration set to " val "ms.")
}


EditTolerance(id) {
    global Nodes
    if !Nodes.Has(id)
        return
    node := Nodes[id]
    res := InputBox("Color tolerance 0-255.`nSmall = exact. Bigger = more forgiving.", "Edit Color Tolerance #" id, "w300 h130", node.tolerance)
    if (res.Result = "OK") {
        val := Round(Number(Trim(res.Value)))
        val := Max(0, Min(255, val))
        node.tolerance := val
        UpdateNodeLabel(id)
        SetStatus(TypeName(node.type) " #" id " tolerance set to " val ".")
    }
}


EditFailCheckTrigger(id) {
    global Nodes
    if !Nodes.Has(id)
        return
    node := Nodes[id]

    curMode := FailCheckMode(node)
    if (node.type = "SPECIAL") {
        mode := "seconds"
    } else {
        modeRes := InputBox("How should this box decide when to follow its red fail/break route?`n`nType count = check a number of times`nType seconds = keep checking for a number of seconds", "Set Fail/Break Trigger #" id, "w480 h175", curMode)
        if (modeRes.Result != "OK")
            return

        mode := StrLower(Trim(modeRes.Value))
        if (mode = "time" || mode = "sec" || mode = "second")
            mode := "seconds"
        if (mode != "seconds")
            mode := "count"
    }

    if (mode = "seconds") {
        res := InputBox("How many seconds should it keep checking before following the red fail/break route?`n`nExample: 10", "Set Fail/Break Seconds #" id, "w430 h145", FailCheckSeconds(node))
        if (res.Result != "OK")
            return
        val := Number(Trim(res.Value))
        val := Max(1, Min(3600, val))
        node.failCheckMode := "seconds"
        node.failCheckSeconds := val
        SetStatus(TypeName(node.type) " #" id " fail/break trigger set to " val " seconds.")
    } else {
        res := InputBox("How many times should this box check before following the red fail/break route?`n`nExample: 5", "Set Fail/Break Count #" id, "w430 h145", FailCheckLimit(node))
        if (res.Result != "OK")
            return
        val := Round(Number(Trim(res.Value)))
        val := Max(1, Min(999, val))
        node.failCheckMode := "count"
        node.failCheckLimit := val
        SetStatus(TypeName(node.type) " #" id " fail/break trigger set to " val " checks.")
    }

    UpdateNodeLabel(id)
}

FailCheckMode(node) {
    try mode := StrLower(Trim(node.failCheckMode))
    catch {
        mode := "count"
    }
    return mode = "seconds" ? "seconds" : "count"
}

FailCheckLimit(node) {
    try val := Round(Number(node.failCheckLimit))
    catch {
        val := 5
    }
    return Max(1, Min(999, val))
}

FailCheckSeconds(node) {
    try val := Number(node.failCheckSeconds)
    catch {
        val := 5
    }
    return Max(1, Min(3600, val))
}

FailCheckDisplay(node) {
    if (FailCheckMode(node) = "seconds")
        return FailCheckSeconds(node) "s"
    return FailCheckLimit(node) "x"
}

FailCheckTimedOut(node, startTick) {
    return (A_TickCount - startTick) >= Round(FailCheckSeconds(node) * 1000)
}

NormalizeFailLineMode(mode) {
    mode := StrLower(Trim(mode))
    if (mode = "time" || mode = "sec" || mode = "second")
        mode := "seconds"
    if (mode = "amount" || mode = "times" || mode = "checks" || mode = "check")
        mode := "count"
    if (mode != "seconds" && mode != "count" && mode != "node")
        mode := "node"
    return mode
}

PromptFailLineTrigger(link, sourceNode) {
    srcText := "box #" link.fromId " -> box #" link.toId

    ; Auto Wagon Walker has no useful failed-check count while it is rotating/searching.
    ; For SPECIAL nodes, red break/fail lines are seconds-only and fire while the
    ; walker is stuck in the left-camera color search loop.
    if (sourceNode.type = "SPECIAL") {
        res := InputBox("Auto Wagon Walker break line:`n`n" srcText "`n`nWhen the wagon walker is rotating left/searching for color for this many seconds, follow this red break/fail line.`n`nSeconds:", "Auto Wagon Walker Break Seconds", "w540 h190", FailCheckSeconds(sourceNode))
        if (res.Result != "OK")
            return false
        val := Number(Trim(res.Value))
        val := Max(1, Min(3600, val))
        link.triggerMode := "seconds"
        link.triggerSeconds := val
        link.triggerCount := FailCheckLimit(sourceNode)
        return true
    }

    modeRes := InputBox("Set trigger for this red fail/break line:`n`n" srcText "`n`nType count = after X failed checks`nType seconds = after X seconds", "Set Fail/Break Line Trigger", "w500 h185", "seconds")
    if (modeRes.Result != "OK")
        return false
    mode := NormalizeFailLineMode(modeRes.Value)
    if (mode = "node")
        mode := "seconds"
    if (mode = "seconds") {
        res := InputBox("How many seconds before this red fail/break line runs?`n`nExample: 50", "Fail/Break Line Seconds", "w430 h145", FailCheckSeconds(sourceNode))
        if (res.Result != "OK")
            return false
        val := Number(Trim(res.Value))
        val := Max(1, Min(3600, val))
        link.triggerMode := "seconds"
        link.triggerSeconds := val
        link.triggerCount := FailCheckLimit(sourceNode)
    } else {
        res := InputBox("How many failed checks before this red fail/break line runs?`n`nExample: 5", "Fail/Break Line Count", "w430 h145", FailCheckLimit(sourceNode))
        if (res.Result != "OK")
            return false
        val := Round(Number(Trim(res.Value)))
        val := Max(1, Min(999, val))
        link.triggerMode := "count"
        link.triggerCount := val
        link.triggerSeconds := FailCheckSeconds(sourceNode)
    }
    return true
}

FailLinksFrom(id) {
    global Links
    out := []
    for _, link in Links {
        try linkKind := link.kind
        catch
            linkKind := "normal"
        if (link.fromId = id && linkKind = "fail")
            out.Push(link)
    }
    return out
}

HasCustomFailLink(id) {
    for _, link in FailLinksFrom(id) {
        try mode := NormalizeFailLineMode(link.triggerMode)
        catch
            mode := "node"
        if (mode != "node")
            return true
    }
    return false
}

FailLineMode(link, node) {
    try mode := NormalizeFailLineMode(link.triggerMode)
    catch
        mode := "node"
    if (mode = "node")
        return FailCheckMode(node)
    return mode
}

FailLineCount(link, node) {
    try val := Round(Number(link.triggerCount))
    catch
        val := FailCheckLimit(node)
    return Max(1, Min(999, val))
}

FailLineSeconds(link, node) {
    try val := Number(link.triggerSeconds)
    catch
        val := FailCheckSeconds(node)
    return Max(1, Min(3600, val))
}

FailLineTriggerDisplay(link, node) {
    if (FailLineMode(link, node) = "seconds")
        return FailLineSeconds(link, node) "s"
    return FailLineCount(link, node) "x"
}

FailLineSummary(id) {
    global Nodes
    if !Nodes.Has(id)
        return ""
    node := Nodes[id]
    parts := []
    for _, link in FailLinksFrom(id)
        parts.Push("#" link.toId ":" FailLineTriggerDisplay(link, node))
    text := ""
    for idx, part in parts {
        if (idx > 1)
            text .= ", "
        text .= part
    }
    return text
}


IncomingFailLinksAtConnector(id, side) {
    global Links
    out := []
    for _, link in Links {
        try linkKind := link.kind
        catch
            linkKind := "normal"
        if (linkKind = "fail" && link.toId = id && link.toSide = side)
            out.Push(link)
    }
    return out
}

SameFailLink(a, b) {
    try return (a.fromId = b.fromId && a.fromSide = b.fromSide && a.toId = b.toId && a.toSide = b.toSide && a.kind = b.kind)
    catch
        return false
}

FailLineStopList(link) {
    out := []
    try raw := link.stopSiblingFailTargets
    catch
        raw := ""
    raw := Trim(raw)
    if (raw = "")
        return out
    for _, part in StrSplit(raw, ",") {
        v := Round(Number(Trim(part)))
        if (v > 0 && !ArrayHasValue(out, v))
            out.Push(v)
    }
    return out
}

ArrayHasValue(arr, value) {
    for _, item in arr {
        if (item = value)
            return true
    }
    return false
}

JoinNumberArray(arr) {
    text := ""
    for idx, item in arr {
        if (idx > 1)
            text .= ","
        text .= item
    }
    return text
}

LinkStopsSibling(link, targetId) {
    for _, id in FailLineStopList(link) {
        if (id = targetId)
            return true
    }
    return false
}

ToggleStopSiblingForFailLink(link, targetId, *) {
    arr := FailLineStopList(link)
    found := false
    newArr := []
    for _, id in arr {
        if (id = targetId) {
            found := true
            continue
        }
        newArr.Push(id)
    }
    if !found
        newArr.Push(targetId)
    link.stopSiblingFailTargets := JoinNumberArray(newArr)
    try SaveBoard(false)
    SetStatus("Priority break line #" link.fromId " -> #" link.toId (found ? " now allows " : " now stops ") "sibling route to #" targetId ".")
}

ClearStopSiblingFailLink(link, *) {
    link.stopSiblingFailTargets := ""
    try SaveBoard(false)
    SetStatus("Priority stop list cleared for break line #" link.fromId " -> #" link.toId ".")
}

ShowStopSiblingFailMenuForLink(link, *) {
    global Nodes
    if !Nodes.Has(link.fromId) {
        SetStatus("Original break node no longer exists.")
        return
    }
    sourceNode := Nodes[link.fromId]
    siblings := []
    for _, sib in FailLinksFrom(link.fromId) {
        if !SameFailLink(sib, link)
            siblings.Push(sib)
    }
    if (siblings.Length = 0) {
        MsgBox("No other red break/fail lines start from box #" link.fromId ".", "Stop break loop")
        return
    }
    m := Menu()
    for _, sib in siblings {
        checked := LinkStopsSibling(link, sib.toId)
        label := (checked ? "✓ Stop " : "Stop ") "Node #" sib.toId " route (" FailLineTriggerDisplay(sib, sourceNode) ")"
        m.Add(label, ToggleStopSiblingForFailLink.Bind(link, sib.toId))
    }
    if (Trim(link.stopSiblingFailTargets) != "")
        m.Add("Clear stopped break loops", ClearStopSiblingFailLink.Bind(link))
    m.Show()
}

ShowStopBreakLoopMenu(id, side, *) {
    global Nodes
    incoming := IncomingFailLinksAtConnector(id, side)
    if (incoming.Length = 0) {
        SetStatus("No incoming red break/fail line is connected to this red port.")
        return
    }
    if (incoming.Length = 1) {
        ShowStopSiblingFailMenuForLink(incoming[1])
        return
    }
    m := Menu()
    for _, link in incoming {
        label := "Configure Node #" link.fromId " -> Node #" link.toId " (" FailLineTriggerDisplay(link, Nodes[link.fromId]) ")"
        m.Add(label, ShowStopSiblingFailMenuForLink.Bind(link))
    }
    m.Show()
}

FailLineReady(link, node, attempt, elapsed) {
    mode := FailLineMode(link, node)
    if (mode = "seconds")
        return elapsed >= FailLineSeconds(link, node)
    return attempt >= FailLineCount(link, node)
}

FailLineHitText(link, node) {
    if (FailLineMode(link, node) = "seconds")
        return "#" link.toId " at " FailLineSeconds(link, node) "s"
    return "#" link.toId " at " FailLineCount(link, node) "x"
}

PersistentFailLineStartTick(node, fallbackTick) {
    ; Count-triggered red lines should be allowed to loop normally while a longer
    ; seconds-triggered priority line keeps counting in the background. This timer
    ; is cleared when the source box finally passes, when the flow starts fresh, or
    ; when a priority reset line fires.
    try tick := node.failLineStartedTick
    catch {
        tick := 0
    }
    if (!tick) {
        tick := fallbackTick
        try node.failLineStartedTick := tick
    }
    return tick
}

FailLineTriggered(node, attempt, failStartTick, &desc) {
    persistentStartTick := PersistentFailLineStartTick(node, failStartTick)
    elapsed := (A_TickCount - persistentStartTick) / 1000
    links := FailLinksFrom(node.id)
    hitLinks := []
    for _, link in links {
        if FailLineReady(link, node, attempt, elapsed)
            hitLinks.Push(link)
    }
    if (hitLinks.Length = 0) {
        desc := ""
        return false
    }

    ; Priority rule: a priority red line only suppresses its sibling AFTER the
    ; priority line is actually ready. Before that, the shorter count/seconds loop
    ; is still allowed to run. This lets, for example, #1 -> #2 after 3 checks loop
    ; normally while #1 -> #3 after 10s keeps counting in the background.
    finalLinks := []
    suppressed := []
    for _, hit in hitLinks {
        blocked := false
        for _, priority in links {
            if SameFailLink(priority, hit)
                continue
            if (LinkStopsSibling(priority, hit.toId) && FailLineReady(priority, node, attempt, elapsed)) {
                blocked := true
                suppressed.Push("#" hit.toId " stopped by priority #" priority.toId)
                break
            }
        }
        if !blocked
            finalLinks.Push(hit)
    }

    if (finalLinks.Length = 0) {
        desc := ""
        if (suppressed.Length > 0) {
            waitText := ""
            for idx, part in suppressed {
                if (idx > 1)
                    waitText .= ", "
                waitText .= part
            }
            SetStatus("Box #" node.id " lower break route suppressed: " waitText ".")
        }
        return false
    }

    targets := []
    parts := []
    for _, link in finalLinks {
        targets.Push(link.toId)
        parts.Push(FailLineHitText(link, node))
    }
    try node.triggeredFailTargets := targets
    ; If a priority/hard-reset line fired, clear the persistent seconds timer so
    ; the next fresh attempt does not inherit the old elapsed time.
    for _, link in finalLinks {
        try stopList := Trim(link.stopSiblingFailTargets)
        catch {
            stopList := ""
        }
        if (stopList != "") {
            try node.failLineStartedTick := 0
            break
        }
    }
    desc := ""
    for idx, part in parts {
        if (idx > 1)
            desc .= ", "
        desc .= part
    }
    if (suppressed.Length > 0) {
        desc .= " | stopped "
        for idx, part in suppressed {
            if (idx > 1)
                desc .= ", "
            desc .= part
        }
    }
    return true
}

TakeTriggeredFailTargets(id) {
    global Nodes
    out := []
    if !Nodes.Has(id)
        return out
    node := Nodes[id]
    try raw := node.triggeredFailTargets
    catch
        raw := ""
    if IsObject(raw) {
        for _, tid in raw
            out.Push(tid)
    }
    try node.triggeredFailTargets := []
    return out
}

ResetFailRouteWatch(node) {
    ; Clears transient fail-route stopwatch/counter state so loop-back routes start clean.
    ; This is intentionally not saved to the board file.
    try node.failRouteStartedTick := 0
    try node.failRouteAttempt := 0
    try node.failRouteLastSeenTick := A_TickCount
    try node.failRouteResetRequestedTick := 0
    try node.failRouteResetHandledTick := 0
}

BeginNodeRunToken(node) {
    global FlowNodeRunSeq
    FlowNodeRunSeq += 1
    try node.nodeRunToken := FlowNodeRunSeq
    ; Starting a new attempt must erase any old selected red-route target.
    ; Otherwise a previous fail route can leak into a later successful run.
    try node.triggeredFailTargets := []
    try node.failRouteStartedTick := A_TickCount
    try node.failRouteAttempt := 0
    try node.failRouteResetRequestedTick := 0
    try node.failRouteResetHandledTick := 0
    return FlowNodeRunSeq
}

RequestFailCheckTimerReset(node) {
    ; If a loop/link tries to start an OCR/color box that is already checking,
    ; request the active fail/break seconds timer to restart instead of letting
    ; the old stopwatch keep counting in the background.
    try node.failRouteResetRequestedTick := A_TickCount
    try node.failRouteAttempt := 0
}

MaybeResetFailCheckTimer(node, &failStartTick, &attempt) {
    try req := node.failRouteResetRequestedTick
    catch {
        req := 0
    }
    try handled := node.failRouteResetHandledTick
    catch {
        handled := 0
    }
    if (req && req != handled) {
        failStartTick := A_TickCount
        attempt := 0
        try node.failRouteResetHandledTick := req
        try node.failRouteStartedTick := failStartTick
        return true
    }
    return false
}

MarkFailCheckPassed(node) {
    ; Success must wipe any old fail/break stopwatch/counter so the next loop-back
    ; begins from 0 checks / 0 seconds. It also clears stale red-route targets so
    ; a previous fail route cannot run after a later successful detection/click.
    ResetFailRouteWatch(node)
    try node.triggeredFailTargets := []
    try node.failLineStartedTick := 0
    try node.wagonBreakStartedTick := 0
    try node.failRouteLastPassTick := A_TickCount
}

ContinueFromIfNodeRunCurrent(id, failed := false, gen := "", nodeToken := 0, *) {
    global Nodes
    if !Nodes.Has(id)
        return
    try curToken := Nodes[id].nodeRunToken
    catch {
        curToken := 0
    }
    if (nodeToken && curToken && nodeToken != curToken)
        return
    ContinueFrom(id, failed, gen)
}

EditSpecialColorDelay(id) {
    global Nodes
    if !Nodes.Has(id)
        return
    node := Nodes[id]
    res := InputBox("Seconds to wait after the FIRST color is found, before checking the region for the SECOND color:", "Edit Special Color Delay #" id, "w390 h135", node.specialDelay)
    if (res.Result = "OK") {
        val := Number(Trim(res.Value))
        if (val < 0)
            val := 0
        node.specialDelay := val
        UpdateNodeLabel(id)
        SetStatus("Special Color #" id " delay set to " val " seconds.")
    }
}

ShowColorEditor(id) {
    global Nodes
    if !Nodes.Has(id)
        return
    node := Nodes[id]

    cg := Gui("+AlwaysOnTop -DPIScale", "Edit Color #" id)
    cg.BackColor := "F5F5F5"
    cg.SetFont("s9", "Segoe UI")

    hexNoPrefix := NormalizeHex(node.colorHex, false)
    bar := cg.AddProgress("x12 y12 w260 h34 Range0-100 c" hexNoPrefix " Background" hexNoPrefix " -Smooth")
    bar.Value := 100
    cg.AddText("x12 y58 w70 h24 +0x200", "Hex code:")
    hexEdit := cg.AddEdit("x82 y58 w105 h24", node.colorHex)
    pickBtn := cg.AddButton("x195 y56 w78 h28", "Pick Color")
    saveBtn := cg.AddButton("x80 y96 w85 h28", "Save")
    cancelBtn := cg.AddButton("x175 y96 w85 h28", "Cancel")

    pickBtn.OnEvent("Click", (*) => (cg.Destroy(), StartPick("color", id)))
    saveBtn.OnEvent("Click", (*) => SaveColorFromEditor(id, hexEdit.Value, cg))
    cancelBtn.OnEvent("Click", (*) => cg.Destroy())

    cg.Show("w286 h138")
}

SaveColorFromEditor(id, hexValue, cg) {
    global Nodes
    if !Nodes.Has(id)
        return
    normalized := NormalizeHex(hexValue, true)
    if (normalized = "") {
        MsgBox("Invalid hex. Use something like 0x1FE744 or #1FE744.", "Invalid color")
        return
    }
    Nodes[id].colorHex := normalized
    UpdateNodeLabel(id)
    try cg.Destroy()
    SetStatus(TypeName(Nodes[id].type) " #" id " hex set to " normalized ".")
}

StartPick(kind, id) {
    global PendingPick, Nodes
    PendingPick := {kind: kind, id: id}
    switch kind {
        case "color":
            StartPickPreview()
            try ntype := Nodes[id].type
            catch
                ntype := "COLOR"
            if (ntype = "COLOR")
                SetStatus("Middle-click the exact pixel for Color Search #" id ". It saves that color and coordinate. Esc cancels.")
            else if (ntype = "COLORCLICK")
                SetStatus("Middle-click the target color for Color Click #" id ". It will scan Roblox client and click where found. Esc cancels.")
            else
                SetStatus("Middle-click the target color for Color Search Client #" id ". It will scan the whole Roblox client. Esc cancels.")
        case "specialColor":
            StartPickPreview()
            SetStatus("Middle-click the target screen color for Special Function #" id ". Live color preview is above your cursor. Esc cancels.")
        case "specialBoxFirstColor":
            StartPickPreview()
            SetStatus("Middle-click the FIRST color for Special Color #" id ". It will scan the whole Roblox client. Esc cancels.")
        case "specialBoxSecondColor":
            StartPickPreview()
            SetStatus("Middle-click the SECOND color for Special Color #" id ". It will scan only the editable region box. Esc cancels.")
        case "click":
            StopPickPreview()
            SetStatus("Middle-click the exact screen location this click box should click for box #" id ".")
    }
}

HasPendingPick(*) {
    global PendingPick
    return IsObject(PendingPick)
}

HandleMiddlePick() {
    global PendingPick, Nodes, mainGui
    if !IsObject(PendingPick)
        return

    id := PendingPick.id
    kind := PendingPick.kind
    PendingPick := ""
    StopPickPreview()

    if !Nodes.Has(id)
        return

    MouseGetPos(&mx, &my)
    node := Nodes[id]

    if (kind = "cameraRotateStart") {
        node.cameraStartX := mx
        node.cameraStartY := my
        node.cameraEndX := ""
        node.cameraEndY := ""
        DrawCameraPointOverlay(node)
        PendingPick := {kind: "cameraRotateEnd", id: id}
        ToolTip("Start point saved. Middle-click the END point for Camera Rotate #" id ". Esc cancels.")
        UpdateNodeLabel(id)
        return
    } else if (kind = "cameraRotateEnd") {
        node.cameraEndX := mx
        node.cameraEndY := my
        DrawCameraPointOverlay(node, true)
        UpdateNodeLabel(id)
        try SaveBoard(false)
        try mainGui.Show()
        ToolTip("Camera Rotate #" id " points saved.")
        SetTimer(() => ToolTip(), -900)
        SetStatus("Camera Rotate #" id " points saved: " node.cameraStartX "," node.cameraStartY " -> " node.cameraEndX "," node.cameraEndY ".")
        return
    } else if (kind = "color") {
        color := PixelGetColor(mx, my, "RGB")
        node.colorX := mx
        node.colorY := my
        if ScreenToRobloxRelExact(mx, my, &rx, &ry, &cx, &cy, &cw, &ch) {
            node.colorRelX := rx
            node.colorRelY := ry
            node.colorUseRel := 1
            node.colorPickClientX := cx
            node.colorPickClientY := cy
            node.colorPickClientW := cw
            node.colorPickClientH := ch
            locText := "screen " mx "," my " / Roblox R " rx "," ry " saved on " cw "x" ch
        } else {
            node.colorRelX := ""
            node.colorRelY := ""
            node.colorUseRel := 0
            node.colorPickClientX := ""
            node.colorPickClientY := ""
            node.colorPickClientW := ""
            node.colorPickClientH := ""
            locText := "screen " mx "," my " (not inside Roblox client)"
        }
        node.colorHex := NormalizeHex(color, true)
        UpdateNodeLabel(id)
        SetStatus(TypeName(node.type) " #" id " set to " node.colorHex " at " locText ".")
    } else if (kind = "specialColor") {
        color := PixelGetColor(mx, my, "RGB")
        node.colorHex := NormalizeHex(color, true)
        UpdateNodeLabel(id)
        SetStatus("Special Function #" id " target color set to " node.colorHex ".")
    } else if (kind = "specialBoxFirstColor") {
        color := PixelGetColor(mx, my, "RGB")
        node.colorHex := NormalizeHex(color, true)
        UpdateNodeLabel(id)
        SetStatus("Special Color #" id " FIRST color set to " node.colorHex ". It searches the whole Roblox client for this color.")
    } else if (kind = "specialBoxSecondColor") {
        color := PixelGetColor(mx, my, "RGB")
        node.specialColor2Hex := NormalizeHex(color, true)
        UpdateNodeLabel(id)
        SetStatus("Special Color #" id " SECOND color set to " node.specialColor2Hex ". It searches only the editable region for this color.")
    } else if (kind = "click") {
        node.clickX := mx
        node.clickY := my
        if ScreenToRobloxRelExact(mx, my, &rx, &ry, &cx, &cy, &cw, &ch) {
            node.clickRelX := rx
            node.clickRelY := ry
            node.clickUseRel := 1
            node.clickPickClientX := cx
            node.clickPickClientY := cy
            node.clickPickClientW := cw
            node.clickPickClientH := ch
            locText := "screen " mx "," my " / Roblox R " rx "," ry " saved on " cw "x" ch
        } else {
            node.clickRelX := ""
            node.clickRelY := ""
            node.clickUseRel := 0
            node.clickPickClientX := ""
            node.clickPickClientY := ""
            node.clickPickClientW := ""
            node.clickPickClientH := ""
            locText := "screen " mx "," my " (not inside Roblox client)"
        }
        UpdateNodeLabel(id)
        SetStatus(TypeName(node.type) " #" id " click location set to " locText ".")
    }
}


ClearCameraPointOverlay(*) {
    global cameraPointOverlayGuis
    try SetTimer(ClearCameraPointOverlay, 0)
    for _, g in cameraPointOverlayGuis {
        try g.Destroy()
    }
    cameraPointOverlayGuis := []
}

AddCameraOverlayGui(x, y, w, h, color := "00D7FF", circle := false) {
    global cameraPointOverlayGuis
    g := Gui("+AlwaysOnTop -Caption +ToolWindow -DPIScale +E0x20")
    g.BackColor := color
    g.Show("x" Round(x) " y" Round(y) " w" Round(w) " h" Round(h) " NoActivate")
    if circle {
        try WinSetRegion("0-0 w" Round(w) " h" Round(h) " E", "ahk_id " g.Hwnd)
    }
    cameraPointOverlayGuis.Push(g)
    return g
}

DrawCameraPointOverlay(node, autoClear := false) {
    ClearCameraPointOverlay()
    if (node.cameraStartX = "" || node.cameraStartY = "")
        return

    sx := Round(Number(node.cameraStartX))
    sy := Round(Number(node.cameraStartY))
    dot := 10
    AddCameraOverlayGui(sx - dot//2, sy - dot//2, dot, dot, "00D7FF", true)

    if (node.cameraEndX != "" && node.cameraEndY != "") {
        ex := Round(Number(node.cameraEndX))
        ey := Round(Number(node.cameraEndY))

        dx := ex - sx
        dy := ey - sy
        dist := Sqrt(dx*dx + dy*dy)
        steps := Max(1, Round(dist / 7))
        Loop steps {
            t := A_Index / steps
            lx := sx + dx * t
            ly := sy + dy * t
            AddCameraOverlayGui(lx - 2, ly - 2, 4, 4, "00A2FF", false)
        }

        AddCameraOverlayGui(ex - dot//2, ey - dot//2, dot, dot, "00D7FF", true)
    }

    if autoClear
        SetTimer(ClearCameraPointOverlay, -2200)
}


StartPickPreview() {
    global pickPreviewGui, pickPreviewBar, pickPreviewText
    StopPickPreview()
    pickPreviewGui := Gui("+AlwaysOnTop -Caption +ToolWindow -DPIScale")
    pickPreviewGui.BackColor := "202020"
    pickPreviewBar := pickPreviewGui.AddProgress("x6 y6 w90 h26 Range0-100 cFFFFFF BackgroundFFFFFF -Smooth")
    pickPreviewBar.Value := 100
    pickPreviewText := pickPreviewGui.AddText("x0 y34 w102 h18 +Center cFFFFFF", "0xFFFFFF")
    pickPreviewGui.Show("x0 y0 w102 h56 NoActivate")
    SetTimer(UpdatePickPreview, 35)
}

StopPickPreview(*) {
    global pickPreviewGui, pickPreviewBar, pickPreviewText
    SetTimer(UpdatePickPreview, 0)
    try pickPreviewGui.Destroy()
    pickPreviewGui := ""
    pickPreviewBar := ""
    pickPreviewText := ""
}

UpdatePickPreview(*) {
    global PendingPick, pickPreviewGui, pickPreviewBar, pickPreviewText
    if !IsObject(PendingPick) || (PendingPick.kind != "color" && PendingPick.kind != "specialColor" && PendingPick.kind != "specialBoxFirstColor" && PendingPick.kind != "specialBoxSecondColor") {
        StopPickPreview()
        return
    }

    MouseGetPos(&mx, &my)
    try color := PixelGetColor(mx, my, "RGB")
    catch
        color := "0x000000"

    hex := NormalizeHex(color, true)
    hexNoPrefix := NormalizeHex(color, false)
    if (hexNoPrefix = "")
        hexNoPrefix := "000000"

    try {
        pickPreviewBar.Opt("c" hexNoPrefix " Background" hexNoPrefix)
        pickPreviewText.Value := hex
        pickPreviewGui.Show("x" (mx - 51) " y" (my - 68) " w102 h56 NoActivate")
    }
}

NormalizeHex(hex, withPrefix := true) {
    h := Trim(hex)
    h := RegExReplace(h, "i)^#", "")
    h := RegExReplace(h, "i)^0x", "")
    h := RegExReplace(h, "\s", "")
    if !RegExMatch(h, "i)^[0-9a-f]{6}$")
        return ""
    h := StrUpper(h)
    return withPrefix ? "0x" h : h
}

DeleteNode(id) {
    global Nodes, HwndToNode, HwndToConnector, Links, ActiveOCRRegionNodeId, MainStartNodeId, DisconnectStartNodeId
    if (ActiveOCRRegionNodeId = id) {
        HideOcrRegion()
        ActiveOCRRegionNodeId := 0
    }
    if !Nodes.Has(id)
        return
    node := Nodes[id]

    if IsObject(node.bg) {
        try node.bg.Opt("+Hidden")
        try HwndToNode.Delete(node.bg.Hwnd)
    }
    try node.ctrl.Opt("+Hidden")
    try HwndToNode.Delete(node.ctrl.Hwnd)
    for side, c in node.connectors {
        try c.Opt("+Hidden")
        try HwndToConnector.Delete(c.Hwnd)
    }
    for side, c in node.failConnectors {
        try c.Opt("+Hidden")
        try HwndToConnector.Delete(c.Hwnd)
    }
    for side, c in node.breakConnectors {
        try c.Opt("+Hidden")
        try HwndToConnector.Delete(c.Hwnd)
    }
    Nodes.Delete(id)
    if (MainStartNodeId = id)
        MainStartNodeId := 0
    if (DisconnectStartNodeId = id)
        DisconnectStartNodeId := 0

    newLinks := []
    for link in Links {
        if (link.fromId = id || link.toId = id) {
            RetireLinkControls(link)
        } else {
            newLinks.Push(link)
        }
    }
    Links := newLinks
    RebuildAllLinkControls()
    RedrawLinks(false)
    ForceBoardRedraw()
    UpdateAllNodeLabels()
    SetStatus("Deleted box #" id ".")
}

; -----------------------------
; Links / Lucid-style side connectors
; -----------------------------
ConnectorClick(id, side, kind := "normal", *) {
    global PendingConnector, PendingFailConnector, PendingBreakConnector, Links
    global LastConnectorClickId, LastConnectorClickSide, LastConnectorClickKind, LastConnectorClickTick

    ; Red fail port clicked directly: start a fail line unless one is already pending.
    if (kind = "fail" && !IsObject(PendingFailConnector)) {
        PendingConnector := ""
        PendingFailConnector := {id: id, side: side}
        RefreshFailPorts()
        RedrawLinks()
        SetStatus("Red fail connector selected: box #" id " " side ". Click any destination side dot to finish the red fail line.")
        return
    }

    ; Green stop-other port clicked directly: start/continue a break line unless one is already pending.
    if (kind = "break" && !IsObject(PendingBreakConnector)) {
        PendingConnector := ""
        PendingFailConnector := ""
        PendingBreakConnector := {id: id, side: side}
        RefreshFailPorts()
        RedrawLinks()
        SetStatus("Green stop-other connector selected: box #" id " " side ". Click side dots of the parallel boxes to stop when this box passes. Click this green port again to finish.")
        return
    }

    if IsObject(PendingFailConnector) {
        fromId := PendingFailConnector.id
        fromSide := PendingFailConnector.side
        if (Nodes.Has(fromId) && Nodes.Has(id) && NodeBoard(Nodes[fromId]) != NodeBoard(Nodes[id])) {
            SetStatus("Cannot connect main board boxes to disconnect board boxes.")
            PendingFailConnector := ""
            RefreshFailPorts()
            return
        }
        if (fromId = id && fromSide = side) {
            PendingFailConnector := ""
            RefreshFailPorts()
            RedrawLinks()
            SetStatus("Fail connection cancelled.")
            return
        }

        ; Loop-back fail lines are allowed automatically. This supports recovery/break routes
        ; that return to the selected start of the main loop without a warning box.
        isLoop := WouldCreateLinkLoop(fromId, id) ? 1 : 0

        link := LinkData(fromId, fromSide, id, side, "fail", isLoop)
        link.board := NodeBoard(Nodes[fromId])
        if !PromptFailLineTrigger(link, Nodes[fromId]) {
            PendingFailConnector := ""
            RefreshFailPorts()
            RedrawLinks()
            SetStatus("Red fail/break line creation cancelled.")
            return
        }
        link.ctrls := NewLineControls(8, link.board)
        Links.Push(link)
        PendingFailConnector := ""
        RefreshFailPorts()
        RedrawLinks()
        SetStatus("Red fail/break line connected: box #" fromId " -> box #" id " after " FailLineTriggerDisplay(link, Nodes[fromId]) ".")
        try SaveBoard(false)
        return
    }

    if IsObject(PendingBreakConnector) {
        fromId := PendingBreakConnector.id
        fromSide := PendingBreakConnector.side
        if (Nodes.Has(fromId) && Nodes.Has(id) && NodeBoard(Nodes[fromId]) != NodeBoard(Nodes[id])) {
            SetStatus("Cannot connect main board boxes to disconnect board boxes.")
            PendingBreakConnector := ""
            RefreshFailPorts()
            return
        }
        if (fromId = id && fromSide = side) {
            PendingBreakConnector := ""
            RefreshFailPorts()
            RedrawLinks()
            SetStatus("Stop-other line selection finished.")
            return
        }

        ; Green break/stop lines are not normal flow. They tell a successful source box
        ; to cancel the target parallel branch(es). Keep pending active so one source can
        ; connect to many targets quickly.
        if BreakLinkExists(fromId, fromSide, id, side) {
            SetStatus("That green stop-other line already exists. Click another target or click the source green port to finish.")
            return
        }
        link := LinkData(fromId, fromSide, id, side, "break", 0)
        link.board := NodeBoard(Nodes[fromId])
        link.ctrls := NewLineControls(8, link.board)
        Links.Push(link)
        RedrawLinks()
        SetStatus("Green stop-other line connected: box #" fromId " will stop box #" id " when it passes. Click another target or click the source green port to finish.")
        return
    }

    ; Text controls do not always fire a reliable DoubleClick event in AHK v2,
    ; so detect two quick clicks on the same exact port too.
    now := A_TickCount
    if (LastConnectorClickId = id && LastConnectorClickSide = side && LastConnectorClickKind = kind && now - LastConnectorClickTick <= 420) {
        LastConnectorClickTick := 0
        LastConnectorClickId := 0
        LastConnectorClickSide := ""
        LastConnectorClickKind := ""
        PendingConnector := ""

        if RemoveLinkAtConnector(id, side, kind) {
            SetStatus("Disconnected " kind " line on box #" id " " side ".")
        } else {
            SetStatus("No " kind " connection on box #" id " " side " to disconnect.")
        }
        return
    }

    LastConnectorClickId := id
    LastConnectorClickSide := side
    LastConnectorClickKind := kind
    LastConnectorClickTick := now

    if (kind != "normal")
        return

    if !IsObject(PendingConnector) {
        PendingConnector := {id: id, side: side}
        SetStatus("Normal connector selected: box #" id " " side ". Click another normal side dot to connect. Double-click to disconnect.")
        return
    }

    if (PendingConnector.id = id && PendingConnector.side = side) {
        PendingConnector := ""
        SetStatus("Connection cancelled.")
        return
    }

    if (Nodes.Has(PendingConnector.id) && Nodes.Has(id) && NodeBoard(Nodes[PendingConnector.id]) != NodeBoard(Nodes[id])) {
        PendingConnector := ""
        SetStatus("Cannot connect main board boxes to disconnect board boxes.")
        return
    }

    linkKind := "normal"
    ; Normal loop-back links are allowed automatically. Use right-click -> Start on this function
    ; to choose the intended first box when the board contains a closed loop.
    isLoop := WouldCreateLinkLoop(PendingConnector.id, id) ? 1 : 0

    link := LinkData(PendingConnector.id, PendingConnector.side, id, side, linkKind, isLoop)
    link.board := NodeBoard(Nodes[PendingConnector.id])
    link.ctrls := NewLineControls(8, link.board)
    Links.Push(link)
    PendingConnector := ""
    RedrawLinks()
    if (isLoop)
        SetStatus("Normal flow loop connected: box #" link.fromId " -> box #" link.toId ".")
    else
        SetStatus("Connected box #" link.fromId " -> box #" link.toId ".")
}

WM_LBUTTONDBLCLK(wParam, lParam, msg, hwnd) {
    global HwndToConnector, PendingConnector, PendingFailConnector, PendingBreakConnector
    global LastConnectorClickId, LastConnectorClickSide, LastConnectorClickKind, LastConnectorClickTick

    if !HwndToConnector.Has(hwnd)
        return

    info := HwndToConnector[hwnd]
    kind := info.HasOwnProp("kind") ? info.kind : "normal"
    PendingConnector := ""
    PendingFailConnector := ""
    PendingBreakConnector := ""
    RefreshFailPorts()
    LastConnectorClickId := 0
    LastConnectorClickSide := ""
    LastConnectorClickKind := ""
    LastConnectorClickTick := 0

    if RemoveLinkAtConnector(info.id, info.side, kind) {
        SetStatus("Disconnected " kind " line on box #" info.id " " info.side ".")
    } else {
        SetStatus("No " kind " connection on box #" info.id " " info.side " to disconnect.")
    }
    return 0
}


WM_MBUTTONDBLCLK(wParam, lParam, msg, hwnd) {
    global HwndToNode
    if !HwndToNode.Has(hwnd)
        return
    ToggleNodePortSync(HwndToNode[hwnd])
    return 0
}

RemoveLinkAtConnector(id, side, kindFilter := "") {
    global Links
    removed := false
    newLinks := []

    for _, link in Links {
        try linkKind := link.kind
        catch
            linkKind := "normal"

        sideMatches := ((link.fromId = id && link.fromSide = side) || (link.toId = id && link.toSide = side))
        kindMatches := (kindFilter = "" || linkKind = kindFilter)
        if (sideMatches && kindMatches) {
            RetireLinkControls(link)
            removed := true
        } else {
            newLinks.Push(link)
        }
    }

    Links := newLinks
    if removed {
        ; A normal redraw can leave old Progress controls visually stuck when the
        ; board has many routed segments. Destroy all old line controls and build
        ; the remaining links again from clean controls.
        RebuildAllLinkControls()
        RedrawLinks(false)
        ForceBoardRedraw()
    }
    return removed
}

DestroyLineControl(ctrl) {
    ; Hiding/moving a line segment was not enough on crowded boards; Windows can
    ; keep the old child control visually painted until a stronger repaint.
    ; Destroy the child HWND so the segment cannot stay as a ghost line.
    try ctrl.Opt("+Hidden")
    try ctrl.Move(-30000, -30000, 1, 1)
    try SendToBottom(ctrl)
    try hwnd := ctrl.Hwnd
    catch {
        hwnd := 0
    }
    if (hwnd) {
        try DllCall("DestroyWindow", "Ptr", hwnd, "Int")
    }
}

RetireLineControl(ctrl) {
    DestroyLineControl(ctrl)
}

DestroyAllKnownLineControls() {
    global AllLineControls, Links
    ; Destroy controls referenced by live/removed links plus the global registry.
    for _, link in Links {
        try {
            for _, c in link.ctrls
                DestroyLineControl(c)
            link.ctrls := []
        }
    }
    for _, c in AllLineControls
        DestroyLineControl(c)
    AllLineControls := []
}

RebuildAllLinkControls() {
    global Links
    DestroyAllKnownLineControls()
    for _, link in Links {
        board := "main"
        try board := link.board
        link.ctrls := NewLineControls(8, board)
    }
}

RetireLinkControls(link) {
    try {
        for _, c in link.ctrls
            DestroyLineControl(c)
        link.ctrls := []
    }
}

NewLineControl(board := "main") {
    global AllLineControls
    guiObj := GuiForBoard(board)
    c := guiObj.AddProgress("x0 y0 w1 h1 Range0-100 c000000 Background000000 -Smooth Disabled")
    c.Value := 100
    AllLineControls.Push(c)
    SendToBottom(c)
    return c
}

NewLineControls(count := 8, board := "main") {
    arr := []
    Loop count
        arr.Push(NewLineControl(board))
    return arr
}

EnsureLinkControlCount(link, count) {
    board := "main"
    try board := link.board
    while (link.ctrls.Length < count)
        link.ctrls.Push(NewLineControl(board))
}

SendToBottom(ctrl) {
    ; HWND_BOTTOM = 1, SWP_NOSIZE|SWP_NOMOVE|SWP_NOACTIVATE = 0x13
    try DllCall("SetWindowPos", "Ptr", ctrl.Hwnd, "Ptr", 1, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x13)
}

RedrawLinks(fast := false) {
    global Links, Nodes

    ; Full-board redraw is used only when links are created/deleted/loaded.
    ; Box dragging uses RedrawConnectedLinks(); board panning shifts existing line segments.
    HideAllLinkSegments()
    RefreshFailPorts()
    if !fast
        ForceBoardRedraw()

    for link in Links {
        if (!Nodes.Has(link.fromId) || !Nodes.Has(link.toId))
            continue
        try linkKind := link.kind
        catch
            linkKind := "normal"
        p1 := SidePoint(Nodes[link.fromId], link.fromSide, linkKind)
        p2 := SidePoint(Nodes[link.toId], link.toSide, linkKind)
        if fast
            DrawFastElbow(link, p1.x, p1.y, p2.x, p2.y)
        else
            DrawElbow(link, p1.x, p1.y, p2.x, p2.y)
    }

    ; Always keep function boxes above line controls. This lets a line pass
    ; behind a function instead of visually drawing over the box.
    if fast {
        BringNodesAboveLinks()
    } else {
        BringNodesAboveLinks()
        ForceBoardRedraw()
    }
}

HideAllLinkSegments() {
    global Links
    for link in Links {
        HideLinkSegments(link)
    }
}

HideLinkSegments(link) {
    for c in link.ctrls {
        try c.Opt("+Hidden")
        try c.Move(-20000, -20000, 1, 1)
        try SendToBottom(c)
    }
}

RedrawConnectedLinks(nodeId, fast := false) {
    global Links, Nodes

    ; Redraw only the links that touch nodeId. This is used while moving one box
    ; and on mouse-up after moving one box. It keeps every unrelated line exactly
    ; where it was, which makes dragging much smoother when the board is crowded.
    if !Nodes.Has(nodeId)
        return

    for link in Links {
        if (link.fromId != nodeId && link.toId != nodeId)
            continue
        if (!Nodes.Has(link.fromId) || !Nodes.Has(link.toId))
            continue
        try linkKind := link.kind
        catch
            linkKind := "normal"
        HideLinkSegments(link)
        p1 := SidePoint(Nodes[link.fromId], link.fromSide, linkKind)
        p2 := SidePoint(Nodes[link.toId], link.toSide, linkKind)
        if fast
            DrawFastElbow(link, p1.x, p1.y, p2.x, p2.y)
        else
            DrawElbow(link, p1.x, p1.y, p2.x, p2.y)
    }

    ; The moved node and every other function box must stay above any
    ; redrawn line segment, so crossing lines appear underneath boxes.
    if fast
        BringNodesAboveLinks()
    else
        BringNodesAboveLinks()
}

ShiftAllLinkSegments(dx, dy, board := "") {
    global Links
    dx := Round(dx), dy := Round(dy)
    if (dx = 0 && dy = 0)
        return
    for link in Links {
        if (board != "") {
            try {
                if (link.board != board)
                    continue
            }
        }
        for c in link.ctrls {
            try {
                c.GetPos(&x, &y, &w, &h)
                c.Move(x + dx, y + dy, w, h)
            }
        }
    }
}

ForceBoardRedraw() {
    global mainGui, DisconnectBoardGui
    try DllCall("RedrawWindow", "Ptr", mainGui.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x185)
    if IsObject(DisconnectBoardGui)
        try DllCall("RedrawWindow", "Ptr", DisconnectBoardGui.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x185)
}

BringCtrlToTop(ctrl) {
    ; HWND_TOP = 0, SWP_NOSIZE|SWP_NOMOVE|SWP_NOACTIVATE = 0x13
    try DllCall("SetWindowPos", "Ptr", ctrl.Hwnd, "Ptr", 0, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x13)
}

BringAllNodesToFront() {
    global Nodes
    for _, node in Nodes {
        BringSingleNodeToFront(node)
    }
}

SendAllLinksToBottom(board := "") {
    global Links
    for _, link in Links {
        if (board != "") {
            try {
                if (link.board != board)
                    continue
            }
        }
        for _, c in link.ctrls {
            try SendToBottom(c)
        }
    }
}

BringNodesAboveLinks(board := "") {
    global Nodes
    SendAllLinksToBottom(board)
    for _, node in Nodes {
        if (board != "") {
            try {
                if (node.board != board)
                    continue
            }
        }
        BringSingleNodeToFront(node)
    }
}

BringNodeToFront(id) {
    global Nodes
    if Nodes.Has(id)
        BringSingleNodeToFront(Nodes[id])
}

BringSingleNodeToFront(node) {
    if IsObject(node.bg)
        try BringCtrlToTop(node.bg)
    try BringCtrlToTop(node.ctrl)
    for _, c in node.connectors {
        try BringCtrlToTop(c)
    }
    for _, c in node.failConnectors {
        try BringCtrlToTop(c)
    }
    for _, c in node.breakConnectors {
        try BringCtrlToTop(c)
    }
}

SidePoint(node, side, kind := "normal") {
    cx := node.x + node.w//2
    cy := node.y + node.h//2
    showFail := ShouldShowFailPort(node.id, side)
    showBreak := ShouldShowBreakPort(node.id, side)

    kinds := ["normal"]
    if showFail
        kinds.Push("fail")
    if showBreak
        kinds.Push("break")

    idx := 1
    for i, k in kinds {
        if (k = kind) {
            idx := i
            break
        }
    }
    off := (idx - (kinds.Length + 1) / 2) * 14

    switch side {
        case "top": return {x: cx + off, y: node.y}
        case "right": return {x: node.x + node.w, y: cy + off}
        case "bottom": return {x: cx + off, y: node.y + node.h}
        case "left": return {x: node.x, y: cy + off}
    }
    return {x: cx, y: cy}
}

DrawFastElbow(link, x1, y1, x2, y2) {
    ; Cheap preview route used during live dragging/panning. It is intentionally
    ; simple; the full smart router runs after mouse-up.
    start := {x: Round(x1), y: Round(y1)}
    finish := {x: Round(x2), y: Round(y2)}
    gap := 28
    a := OffsetFromSide(start, link.fromSide, gap)
    b := OffsetFromSide(finish, link.toSide, gap)
    if (link.fromSide = "left" || link.fromSide = "right") {
        midX := Round((a.x + b.x) / 2)
        path := [start, a, {x: midX, y: a.y}, {x: midX, y: b.y}, b, finish]
    } else {
        midY := Round((a.y + b.y) / 2)
        path := [start, a, {x: a.x, y: midY}, {x: b.x, y: midY}, b, finish]
    }
    DrawPathSegments(link, CleanPath(path))
}

DrawElbow(link, x1, y1, x2, y2) {
    ; Smart orthogonal routing. Instead of always drawing through the midpoint,
    ; try lanes around existing node boxes so moving a box does not leave links
    ; visually crossing through the box like the old simple elbow line.
    path := BuildSmartLinkPath(link, x1, y1, x2, y2)
    DrawPathSegments(link, path)
}

DrawPathSegments(link, path) {
    needed := Max(1, path.Length - 1)
    EnsureLinkControlCount(link, Max(needed, 8))

    ; Hide/move all old segments first; only used segments are shown again.
    HideLinkSegments(link)

    segIndex := 0
    Loop path.Length - 1 {
        p1 := path[A_Index]
        p2 := path[A_Index + 1]
        if (p1.x = p2.x && p1.y = p2.y)
            continue
        segIndex += 1
        EnsureLinkControlCount(link, segIndex)
        SetLinkSegmentColor(link.ctrls[segIndex], link.kind)
        MoveSegment(link.ctrls[segIndex], p1.x, p1.y, p2.x, p2.y)
        try link.ctrls[segIndex].Opt("-Hidden")
        SendToBottom(link.ctrls[segIndex])
    }
}

BuildSmartLinkPath(link, x1, y1, x2, y2) {
    global Nodes, BoardX, BoardY, mainGui

    ; Stronger smart orthogonal router.
    ; The old midpoint elbow could still cut through boxes when another box sat
    ; between the two connected nodes. This version builds a small routing grid
    ; around every box edge and searches for a clear path, so links detour around
    ; boxes instead of drawing through them.
    portGap := 38
    obstacleMargin := 14
    laneGap := 22

    start := {x: Round(x1), y: Round(y1)}
    finish := {x: Round(x2), y: Round(y2)}
    a := OffsetFromSide(start, link.fromSide, portGap)
    b := OffsetFromSide(finish, link.toSide, portGap)

    ; Middle route avoids every node box, including the source/target boxes.
    ; The first/last tiny port segments are allowed to leave/enter the box.
    obstacles := GetAllNodeObstacles(obstacleMargin)

    mainGui.GetPos(,, &gw, &gh)
    minX := BoardX + 6
    maxX := gw - 8
    minY := BoardY + 6
    maxY := gh - 8

    xLanes := [a.x, b.x, start.x, finish.x, Round((a.x + b.x) / 2)]
    yLanes := [a.y, b.y, start.y, finish.y, Round((a.y + b.y) / 2)]

    for _, r in obstacles {
        xLanes.Push(r.left - laneGap)
        xLanes.Push(r.right + laneGap)
        yLanes.Push(r.top - laneGap)
        yLanes.Push(r.bottom + laneGap)
    }

    ; Add outside-board lanes so a line can go around a crowded cluster.
    xLanes.Push(minX)
    xLanes.Push(maxX)
    yLanes.Push(minY)
    yLanes.Push(maxY)

    xLanes := UniqueNumericLanes(xLanes, minX, maxX)
    yLanes := UniqueNumericLanes(yLanes, minY, maxY)

    route := FindGridRoute(a, b, xLanes, yLanes, obstacles)
    if (route.Length > 0)
        return CleanPath(ConcatPaths([start], route, [finish]))

    ; Fallback: try the old candidate style, but still avoid non-endpoint boxes.
    ; This keeps the connection visible if the board is packed too tightly.
    obstacles2 := GetLinkObstacles(link.fromId, link.toId, obstacleMargin)
    candidates := []
    candidates.Push([start, a, {x: b.x, y: a.y}, b, finish])
    candidates.Push([start, a, {x: a.x, y: b.y}, b, finish])

    xMid := Round((a.x + b.x) / 2)
    yMid := Round((a.y + b.y) / 2)
    candidates.Push([start, a, {x: xMid, y: a.y}, {x: xMid, y: b.y}, b, finish])
    candidates.Push([start, a, {x: a.x, y: yMid}, {x: b.x, y: yMid}, b, finish])

    for _, path in candidates {
        routedPath := CleanPath(path)
        if IsPathClear(routedPath, obstacles2)
            return routedPath
    }

    return CleanPath([start, a, {x: xMid, y: a.y}, {x: xMid, y: b.y}, b, finish])
}

ConcatPaths(parts*) {
    out := []
    for _, arr in parts {
        for _, p in arr
            out.Push({x: Round(p.x), y: Round(p.y)})
    }
    return out
}

GetAllNodeObstacles(margin) {
    global Nodes
    arr := []
    for _, node in Nodes {
        arr.Push({
            left: node.x - margin,
            top: node.y - margin,
            right: node.x + node.w + margin,
            bottom: node.y + node.h + margin
        })
    }
    return arr
}

UniqueNumericLanes(values, minVal, maxVal) {
    m := Map()
    for _, v in values {
        v := Round(Number(v))
        v := Max(minVal, Min(maxVal, v))
        m[v] := true
    }
    arr := []
    for v, _ in m
        arr.Push(Round(Number(v)))

    ; insertion sort ascending
    Loop arr.Length {
        i := A_Index
        while (i > 1 && arr[i] < arr[i - 1]) {
            tmp := arr[i - 1]
            arr[i - 1] := arr[i]
            arr[i] := tmp
            i -= 1
        }
    }
    return arr
}

FindGridRoute(a, b, xLanes, yLanes, obstacles) {
    points := Map()
    for _, x in xLanes {
        for _, y in yLanes {
            p := {x: Round(x), y: Round(y)}
            points[PointKey(p)] := p
        }
    }

    a := {x: Round(a.x), y: Round(a.y)}
    b := {x: Round(b.x), y: Round(b.y)}
    points[PointKey(a)] := a
    points[PointKey(b)] := b

    startKey := PointKey(a)
    endKey := PointKey(b)
    queue := [startKey]
    came := Map()
    came[startKey] := ""

    qi := 1
    while (qi <= queue.Length) {
        curKey := queue[qi]
        qi += 1
        if (curKey = endKey)
            break

        if !points.Has(curKey)
            continue

        cur := points[curKey]
        neighbors := GridNeighbors(cur, xLanes, yLanes)
        for _, nb in neighbors {
            nbKey := PointKey(nb)
            if came.Has(nbKey)
                continue
            if !SegmentClear(cur.x, cur.y, nb.x, nb.y, obstacles)
                continue
            if !points.Has(nbKey)
                points[nbKey] := {x: Round(nb.x), y: Round(nb.y)}
            came[nbKey] := curKey
            queue.Push(nbKey)
        }
    }

    if !came.Has(endKey)
        return []

    rev := []
    k := endKey
    while (k != "") {
        rev.Push(points[k])
        k := came[k]
    }

    path := []
    idx := rev.Length
    while (idx >= 1) {
        path.Push(rev[idx])
        idx -= 1
    }
    return CleanPath(path)
}

GridNeighbors(cur, xLanes, yLanes) {
    arr := []
    xi := IndexOfLane(xLanes, cur.x)
    yi := IndexOfLane(yLanes, cur.y)

    if (xi > 1)
        arr.Push({x: xLanes[xi - 1], y: cur.y})
    if (xi > 0 && xi < xLanes.Length)
        arr.Push({x: xLanes[xi + 1], y: cur.y})
    if (yi > 1)
        arr.Push({x: cur.x, y: yLanes[yi - 1]})
    if (yi > 0 && yi < yLanes.Length)
        arr.Push({x: cur.x, y: yLanes[yi + 1]})

    return arr
}

IndexOfLane(arr, val) {
    val := Round(Number(val))
    for i, v in arr {
        if (Round(Number(v)) = val)
            return i
    }
    return 0
}

PointKey(p) {
    return Round(p.x) "," Round(p.y)
}

OffsetFromSide(p, side, gap) {
    switch side {
        case "top": return {x: p.x, y: p.y - gap}
        case "right": return {x: p.x + gap, y: p.y}
        case "bottom": return {x: p.x, y: p.y + gap}
        case "left": return {x: p.x - gap, y: p.y}
    }
    return {x: p.x, y: p.y}
}

GetLinkObstacles(fromId, toId, margin) {
    global Nodes
    arr := []
    for id, node in Nodes {
        ; The link is allowed to leave/enter its own boxes through side ports.
        ; It still avoids every other box on the whiteboard.
        if (id = fromId || id = toId)
            continue
        arr.Push({
            left: node.x - margin,
            top: node.y - margin,
            right: node.x + node.w + margin,
            bottom: node.y + node.h + margin
        })
    }
    return arr
}

UniqueSortedLanes(values, minVal, maxVal, preferred) {
    m := Map()
    for _, v in values {
        v := Round(Number(v))
        v := Max(minVal, Min(maxVal, v))
        m[v] := true
    }
    arr := []
    for v, _ in m
        arr.Push(v)
    ; Small insertion sort by distance from the preferred/natural lane.
    Loop arr.Length {
        i := A_Index
        while (i > 1 && Abs(arr[i] - preferred) < Abs(arr[i - 1] - preferred)) {
            tmp := arr[i - 1]
            arr[i - 1] := arr[i]
            arr[i] := tmp
            i -= 1
        }
    }
    return arr
}

CleanPath(path) {
    out := []
    last := ""
    for _, p in path {
        pp := {x: Round(p.x), y: Round(p.y)}
        if IsObject(last) && last.x = pp.x && last.y = pp.y
            continue
        out.Push(pp)
        last := pp
    }

    ; Remove middle points that are still on the same straight line.
    changed := true
    while changed {
        changed := false
        i := 2
        while (i <= out.Length - 1) {
            p0 := out[i - 1], p1 := out[i], p2 := out[i + 1]
            if ((p0.x = p1.x && p1.x = p2.x) || (p0.y = p1.y && p1.y = p2.y)) {
                out.RemoveAt(i)
                changed := true
                continue
            }
            i += 1
        }
    }
    return out
}

IsPathClear(path, obstacles) {
    Loop path.Length - 1 {
        p1 := path[A_Index]
        p2 := path[A_Index + 1]
        if !SegmentClear(p1.x, p1.y, p2.x, p2.y, obstacles)
            return false
    }
    return true
}

SegmentClear(x1, y1, x2, y2, obstacles) {
    x1 := Round(x1), y1 := Round(y1), x2 := Round(x2), y2 := Round(y2)
    if (x1 != x2 && y1 != y2)
        return false

    for _, r in obstacles {
        if (x1 = x2) {
            x := x1
            yMin := Min(y1, y2)
            yMax := Max(y1, y2)
            if (x > r.left && x < r.right && yMax > r.top && yMin < r.bottom)
                return false
        } else {
            y := y1
            xMin := Min(x1, x2)
            xMax := Max(x1, x2)
            if (y > r.top && y < r.bottom && xMax > r.left && xMin < r.right)
                return false
        }
    }
    return true
}

MoveSegment(ctrl, x1, y1, x2, y2) {
    x1 := Round(x1), y1 := Round(y1), x2 := Round(x2), y2 := Round(y2)
    thickness := 3
    half := Floor(thickness / 2)
    if (x1 = x2) {
        x := x1 - half
        y := Min(y1, y2)
        w := thickness
        h := Max(thickness, Abs(y2 - y1))
    } else {
        x := Min(x1, x2)
        y := y1 - half
        w := Max(thickness, Abs(x2 - x1))
        h := thickness
    }
    ctrl.Move(x, y, w, h)
}

SetLinkSegmentColor(ctrl, kind := "normal") {
    color := "000000"
    if (kind = "fail")
        color := "CC0000"
    else if (kind = "break")
        color := "00AA00"
    try ctrl.Opt("c" color " Background" color)
}


OutgoingLinks(id, kind := "normal") {
    global Links
    out := []
    for link in Links {
        try linkKind := link.kind
        catch
            linkKind := "normal"
        if (link.fromId = id && linkKind = kind)
            out.Push(link.toId)
    }
    return out
}

HasFailLink(id) {
    global Links
    for link in Links {
        try linkKind := link.kind
        catch
            linkKind := "normal"
        if (link.fromId = id && linkKind = "fail")
            return true
    }
    return false
}


HasBreakLink(id) {
    global Links
    for link in Links {
        try linkKind := link.kind
        catch
            linkKind := "normal"
        if (link.fromId = id && linkKind = "break")
            return true
    }
    return false
}

BreakTargets(id) {
    global Links
    out := []
    for link in Links {
        try linkKind := link.kind
        catch
            linkKind := "normal"
        if (link.fromId = id && linkKind = "break")
            out.Push(link.toId)
    }
    return out
}


BreakLinkExists(fromId, fromSide, toId, toSide) {
    global Links
    for _, link in Links {
        try linkKind := link.kind
        catch
            linkKind := "normal"
        if (linkKind = "break" && link.fromId = fromId && link.fromSide = fromSide && link.toId = toId && link.toSide = toSide)
            return true
    }
    return false
}

WouldCreateLinkLoop(fromId, toId) {
    ; True when the new link can eventually return to fromId through existing links.
    return LinkPathExists(toId, fromId)
}

LinkPathExists(startId, targetId) {
    global Links
    seen := Map()
    queue := [startId]
    while queue.Length {
        cur := queue.RemoveAt(1)
        if (cur = targetId)
            return true
        if seen.Has(cur)
            continue
        seen[cur] := true
        for link in Links {
            try linkKind := link.kind
            catch
                linkKind := "normal"
            if (linkKind = "break")
                continue
            if (link.fromId = cur)
                queue.Push(link.toId)
        }
    }
    return false
}

IncomingCount(id, kind := "normal") {
    global Links
    count := 0
    for link in Links {
        try linkKind := link.kind
        catch
            linkKind := "normal"
        if (link.toId = id && linkKind = kind)
            count += 1
    }
    return count
}

; -----------------------------
; Flow execution
; -----------------------------
ToggleRun() {
    global Running, FlowCycleMode, FlowCycleStarted, runBtn, ScanMs, Nodes, mainGui, PortConnectEnabled, FlowRunGeneration
    Running := !Running
    FlowRunGeneration += 1
    if Running {
        for _, n in Nodes {
            n.specialAutoStarted := false
            n.specialRunning := false
            try n.specialSuppressUntil := 0
            n.stopRequested := false
            n.flowCancelled := false
            try n.failLineStartedTick := 0
            try n.wagonBreakStartedTick := 0
            try n.triggeredFailTargets := []
        }
        startId := GetMainStartNodeId()
        FlowCycleMode := (startId != 0) || !HasRootStartNode()
        FlowCycleStarted := false
        runBtn.Text := "Pause Flow"
        if (startId)
            SetStatus("Flow running from selected start box #" startId ". It will follow normal/fail loop links from there. Press Esc to stop/show the GUI.")
        else if FlowCycleMode
            SetStatus("Flow running in loop-link mode. No root box found, so the first box will start once and loop through your links. Press Esc to stop/show the GUI.")
        else
            SetStatus("Flow running/repeating. Whiteboard hidden. Press Esc to stop and show it again. Use the window X to close.")
        ; Hide the whiteboard while the flow runs so OCR/color scans do not see the GUI.
        try mainGui.Hide()
        if PortConnectEnabled
            StartPortHeartbeat()
        SetTimer(ScanRootOCRs, ScanMs)
        SetTimer(ScanRootOCRs, -50)
    } else {
        FlowCycleMode := false
        FlowCycleStarted := false
        runBtn.Text := "Start Flow"
        SetTimer(ScanRootOCRs, 0)
        if PortConnectEnabled
            PortSetStage("idle")
        ReleaseSpecialKeys()
        HideSpecialMarker()
        HideStatusOverlay()
        try mainGui.Show()
        SetStatus("Flow paused. You can move/edit boxes safely.")
    }
}

ScanRootOCRs(*) {
    global Running, Nodes, FlowCycleMode, FlowCycleStarted, MainFlowHaltedByDisconnect, FlowRunGeneration
    if !Running
        return

    ; Normal mode: boxes with no incoming links are roots and are scanned repeatedly.
    ; Loop-link mode: if every box has an incoming link, there is no root. In that case,
    ; start the lowest-numbered box once and let the user's last -> first link keep it looping.
    if FlowCycleMode {
        if FlowCycleStarted
            return
        startId := GetMainStartNodeId()
        if (!startId)
            startId := FirstNodeId()
        if (!startId) {
            SetStatus("No boxes found. Add a box first.")
            return
        }
        FlowCycleStarted := true
        if (GetMainStartNodeId())
            SetStatus("Selected-start mode started at box #" startId ". The flow will follow links, including break/fail routes that loop back.")
        else
            SetStatus("Loop-link mode started at box #" startId ". The flow will follow links, including last -> first loops.")
        SetTimer(RunNextNode.Bind(startId, FlowRunGeneration), -50)
        return
    }

    if MainFlowHaltedByDisconnect
        return

    for id, node in Nodes {
        if (NodeBoard(node) != "main")
            continue
        if ((node.type = "OCR" || node.type = "OCRCLICK") && IncomingCount(id) = 0 && !NodeIsBusy(node)) {
            if (A_TickCount - node.lastTrigger > 1800)
                SetTimer(RunNextNode.Bind(id, FlowRunGeneration), -10)
        } else if ((node.type = "SPECIAL" || node.type = "SPECIALCOLOR") && IncomingCount(id) = 0 && !NodeIsBusy(node)) {
            ; Repeat Special Function roots while running, but never overlap the same node.
            if (!node.specialRunning && !NodeIsBusy(node) && A_TickCount - node.lastTrigger > 900)
                SetTimer(RunNextNode.Bind(id, FlowRunGeneration), -10)
        } else if (IncomingCount(id) = 0 && !NodeIsBusy(node) && node.type != "OCR" && node.type != "OCRCLICK" && node.type != "SPECIAL") {
            ; Allows non-OCR roots like Timer/Color/Click to start too.
            if (A_TickCount - node.lastTrigger > 900)
                SetTimer(RunNextNode.Bind(id, FlowRunGeneration), -10)
        }
    }
}

HasRootStartNode() {
    global Nodes
    for id, node in Nodes {
        if (NodeBoard(node) = "main" && IncomingCount(id) = 0)
            return true
    }
    return false
}

NodeIsBusy(node) {
    try {
        return node.flowBusy ? true : false
    } catch {
        return false
    }
}

FirstNodeId() {
    global Nodes
    first := 0
    for id, node in Nodes {
        if (NodeBoard(node) != "main")
            continue
        if (!first || id < first)
            first := id
    }
    return first
}

RunNextNode(id, gen := "", *) {
    global FlowRunGeneration
    if (gen != "" && gen != FlowRunGeneration)
        return
    RunNode(id, 0)
}

RunNextNodeFromSourceIfCurrent(sourceId, targetId, sourceToken := 0, gen := "", *) {
    global Nodes, FlowRunGeneration
    if (gen != "" && gen != FlowRunGeneration)
        return
    if (sourceId && Nodes.Has(sourceId)) {
        try curToken := Nodes[sourceId].nodeRunToken
        catch {
            curToken := 0
        }
        ; If the source box has started a newer attempt, this callback belongs to
        ; an old fail/break route and must not fire anymore. This prevents stale
        ; routes like Text Click #45 -> Scroll #11 from running after #45 later
        ; succeeds and clicks Replay.
        if (sourceToken && curToken && sourceToken != curToken)
            return
    }
    RunNode(targetId, 0)
}


SpecialDuplicateStartSuppressed(node) {
    ; Auto Wagon can be reached by multiple loop/fail routes. If a stale queued
    ; callback reaches it just after a successful run, swallow that duplicate
    ; instead of starting the whole wagon path again.
    try untilTick := Number(node.specialSuppressUntil)
    catch {
        untilTick := 0
    }
    return untilTick && A_TickCount < untilTick
}

RunNode(id, depth := 0) {
    global Nodes, Running, PortConnectEnabled, PortPassword, MainFlowHaltedByDisconnect, MainFlowRestartRequested
    if !Nodes.Has(id)
        return

    node := Nodes[id]
    if (NodeBoard(node) != "disconnect" && !Running)
        return
    if (NodeBoard(node) = "main" && MainFlowRestartRequested)
        return
    if (NodeBoard(node) = "main" && MainFlowHaltedByDisconnect) {
        SetTimer(RunNextNode.Bind(id, FlowRunGeneration), -500)
        return
    }
    if IsNodeStopped(id) {
        node.stopRequested := false
        node.flowCancelled := false
        SetStatus("Box #" id " was skipped because a green stop-other line stopped it.")
        return
    }
    if (node.type = "SPECIAL" && SpecialDuplicateStartSuppressed(node)) {
        remaining := Max(0, Round((Number(node.specialSuppressUntil) - A_TickCount) / 1000, 1))
        SetStatus("Auto Wagon Walker #" id " duplicate/stale start ignored for " remaining "s.")
        return
    }
    if NodeIsBusy(node) {
        ; OCR/color loop-back uses this to reset its fail/break timer.
        ; But Auto Wagon Walker must not queue retries while running: those stale
        ; retries can fire after the double jump/post-walk and start the wagon path
        ; again, causing the 3s walk + color-check bug some PCs reported.
        if (node.type = "SPECIAL") {
            SetStatus("Auto Wagon Walker #" id " is already running; duplicate start ignored.")
        } else if (node.type = "OCR" || node.type = "OCRCLICK" || node.type = "COLOR" || node.type = "COLORCLIENT" || node.type = "COLORCLICK" || node.type = "SPECIALCOLOR") {
            RequestFailCheckTimerReset(node)
            SetStatus("Box #" id " is already running; fail/break timer reset requested for this loop-back.")
        } else {
            SetStatus("Box #" id " is already busy for a moment. Retrying instead of skipping.")
            SetTimer(RunNextNode.Bind(id, FlowRunGeneration), -150)
        }
        return
    }
    node.flowBusy := true
    node.flowCancelled := false
    ResetFailRouteWatch(node)
    runToken := BeginNodeRunToken(node)

    if (PortConnectEnabled && Trim(PortPassword) != "")
        PortSetStage("running:" TypeName(node.type) "#" node.id)
    passed := false

    try {
    switch node.type {
        case "OCR":
            passed := CheckOCR(node)
        case "OCRCLICK":
            passed := CheckOCRClick(node)
        case "COLOR":
            passed := CheckColor(node)
        case "COLORCLIENT":
            passed := CheckColorClient(node)
        case "COLORCLICK":
            passed := CheckColorClick(node)
        case "TIMER":
            ms := Round(Max(0, node.seconds) * 1000)
            SetStatus("Timer #" id " waiting " node.seconds " seconds...")
            node.lastTrigger := A_TickCount
            node.flowBusy := false
            SetTimer(ContinueFromIfNodeRunCurrent.Bind(id, false, FlowRunGeneration, runToken), -ms)
            return
        case "RESIZECLIENT":
            passed := DoResizeClient(node)
        case "LEFTCLICK":
            passed := DoClick(node, "Left")
        case "RIGHTCLICK":
            passed := DoClick(node, "Right")
        case "SCROLLUP":
            passed := DoScroll(node, "Up")
        case "SCROLLDOWN":
            passed := DoScroll(node, "Down")
        case "KEY":
            passed := DoKeyPress(node)
        case "JOINPLACE":
            passed := DoJoinPlace(node)
        case "CAMROTATE":
            passed := DoCameraRotate(node)
        case "SPECIAL":
            passed := RunSpecialFunctionNode(id, true)
        case "SPECIALCOLOR":
            passed := CheckSpecialColorNode(node)
        default:
            passed := false
    }
    } catch as e {
        SetStatus("Box #" id " error: " Shorten(e.Message, 100))
        passed := false
    }

    if (NodeBoard(node) = "main" && MainFlowRestartRequested) {
        node.flowBusy := false
        return
    }

    if (node.flowCancelled || IsNodeStopped(id)) {
        node.flowBusy := false
        node.stopRequested := false
        node.flowCancelled := false
        SetStatus("Box #" id " stopped by green stop-other line.")
        return
    }

    node.flowBusy := false

    if passed {
        MarkFailCheckPassed(node)
        node.lastTrigger := A_TickCount
        ; Auto Wagon Walker sync happens inside the Special Function before double jump,
        ; so do not add another end-of-node barrier for it.
        if (ShouldPortSyncNode(node) && node.type != "SPECIAL") {
            if !PortBarrierSync(node)
                return
        }
        if (node.type = "OCRCLICK")
            SetTimer(ContinueFromIfNodeRunCurrent.Bind(id, false, FlowRunGeneration, runToken), -350)
        else
            ContinueFrom(id, false)
    } else {
        ResetFailRouteWatch(node)
        ContinueFrom(id, true)
    }
}

ContinueFrom(id, failed := false, gen := "", *) {
    global Running, Nodes, MainFlowHaltedByDisconnect, MainFlowRestartRequested, FlowRunGeneration
    if (gen != "" && gen != FlowRunGeneration)
        return
    if !Running
        return
    if (Nodes.Has(id) && NodeBoard(Nodes[id]) = "main" && MainFlowRestartRequested)
        return
    if (Nodes.Has(id) && NodeBoard(Nodes[id]) = "main" && MainFlowHaltedByDisconnect) {
        SetTimer(ContinueFrom.Bind(id, failed, FlowRunGeneration), -500)
        return
    }

    if (Nodes.Has(id) && IsNodeStopped(id)) {
        Nodes[id].stopRequested := false
        Nodes[id].flowCancelled := false
        SetStatus("Box #" id " was stopped by a green stop-other line.")
        return
    }

    if (!failed)
        StopBreakTargets(id)

    if failed {
        outs := TakeTriggeredFailTargets(id)
        if (outs.Length = 0)
            outs := OutgoingLinks(id, "fail")
    } else {
        outs := OutgoingLinks(id, "normal")
    }
    if (outs.Length = 0)
        return

    ; Schedule the next box instead of recursively calling it.
    ; Normal links are black. Fail links are red and run only when the check fails.
    ; Break/stop links are green and do not continue flow; they cancel other parallel branches.
    for nextId in outs {
        if (Nodes.Has(nextId) && IsNodeStopped(nextId))
            continue
        nid := nextId
        delay := 50
        if (Nodes.Has(nid)) {
            try {
                nt := Nodes[nid].type
                if (nt = "LEFTCLICK" || nt = "RIGHTCLICK")
                    delay := 180
            }
        }
        sourceToken := 0
        if Nodes.Has(id) {
            try sourceToken := Nodes[id].nodeRunToken
            catch {
                sourceToken := 0
            }
        }
        SetTimer(RunNextNodeFromSourceIfCurrent.Bind(id, nid, sourceToken, FlowRunGeneration), -delay)
    }
}

StopBreakTargets(sourceId) {
    global Nodes
    targets := BreakTargets(sourceId)
    if (targets.Length = 0)
        return
    for _, tid in targets {
        if Nodes.Has(tid) {
            Nodes[tid].stopRequested := true
            Nodes[tid].flowCancelled := true
            try Nodes[tid].flowBusy := false
        }
    }
    SetStatus("Box #" sourceId " passed. Green stop-other line stopped " targets.Length " parallel function(s).")
}

IsNodeStopped(id) {
    global Nodes
    if !Nodes.Has(id)
        return false
    try return Nodes[id].stopRequested ? true : false
    catch
        return false
}

CancelNodeIfStopped(node) {
    if IsNodeStopped(node.id) {
        node.flowCancelled := true
        return true
    }
    return false
}

NatroMoveCursor(x, y) {
    sx := Round(x)
    sy := Round(y)
    try SendEvent("{Click " sx " " sy " 0}")
    try DllCall("SetCursorPos", "Int", sx, "Int", sy)
    return true
}

NatroStyleClickAt(x, y, button := "Left", delayMs := 120) {
    HideStatusOverlay()
    sx := Round(x)
    sy := Round(y)

    ; Match Natro's reliable Roblox input style more closely:
    ; first make Roblox active, move cursor with Click count 0,
    ; then send the actual click with coordinates through SendEvent.
    ; This fixes cases where a linked/timer-triggered click is swallowed,
    ; while starting directly from the same click node works.
    try ActivateRoblox()
    catch {
        ; Keep going so non-Roblox/manual screen clicks still have a chance.
    }

    NatroMoveCursor(sx, sy)
    Sleep(60)
    try {
        if (button = "Right")
            SendEvent("{Click " sx " " sy " Right}")
        else
            SendEvent("{Click " sx " " sy "}")
    } catch {
        if (button = "Right")
            Click(sx, sy, "Right")
        else
            Click(sx, sy)
    }
    if (delayMs > 0)
        Sleep(delayMs)
}

ClickOCRFoundPoint(x, y) {
    ; Use Natro-style clicking at the detected OCR point,
    ; while keeping the same coordinate logic as before.
    NatroStyleClickAt(x, y, "Left", 150)
}

ClickPointAndWait(x, y, delayMs := 120) {
    NatroStyleClickAt(x, y, "Left", delayMs)
}

ContinueOCRClickUntilNotFound(node, routeStartTick) {
    global Running
    clickCount := 1
    Loop {
        foundAgain := false
        lastX := 0, lastY := 0, lastMatch := ""
        Loop 3 {
            if !Running || CancelNodeIfStopped(node)
                return false
            if CheckDisconnectRouteTimeout(node, routeStartTick, "Text Click #" node.id)
                return false
            Sleep(300)
            try {
                if FindOCRTextLocationInNode(node, &text, &fx, &fy, &matchText) {
                    node.lastOCRText := text
                    foundAgain := true
                    lastX := fx, lastY := fy, lastMatch := matchText
                    SetStatus("Text Click #" node.id " still found '" matchText "' after click " clickCount " on recheck " A_Index "/3.")
                } else {
                    node.lastOCRText := text
                    SetStatus("Text Click #" node.id " not found after click " clickCount " on recheck " A_Index "/3.")
                }
            } catch as e {
                SetStatus("Text Click #" node.id " recheck error " A_Index "/3: " Shorten(e.Message, 90))
            }
        }
        if !foundAgain {
            HideSpecialMarker()
            SetStatus("Text Click #" node.id " no longer found after 3 checks. Continuing flow.")
            return true
        }
        HideSpecialMarker()
        ShowSpecialMarker(lastX, lastY)
        SetStatus("Text Click #" node.id " still present. Clicking again at " lastX "," lastY ".")
        try ClickOCRFoundPoint(lastX, lastY)
        catch as e {
            SetStatus("Text Click repeat click error: " e.Message)
            return false
        }
        clickCount += 1
    }
}

ContinueColorClickUntilNotFound(node, routeStartTick) {
    global Running
    clickCount := 1
    Loop {
        foundAgain := false
        lastX := 0, lastY := 0, lastLoc := ""
        Loop 3 {
            if !Running || CancelNodeIfStopped(node)
                return false
            if CheckDisconnectRouteTimeout(node, routeStartTick, "Color Click #" node.id)
                return false
            Sleep(300)
            HideSpecialMarker()
            if FindColorInRobloxClient(node, &fx, &fy, &locText) {
                foundAgain := true
                lastX := fx, lastY := fy, lastLoc := locText
                ShowSpecialMarker(fx, fy)
                SetStatus("Color Click #" node.id " still found after click " clickCount " on recheck " A_Index "/3 at " locText ".")
            } else {
                SetStatus("Color Click #" node.id " not found after click " clickCount " on recheck " A_Index "/3.")
            }
        }
        if !foundAgain {
            HideSpecialMarker()
            SetStatus("Color Click #" node.id " color no longer found after 3 checks. Continuing flow.")
            return true
        }
        SetStatus("Color Click #" node.id " color still present. Clicking again at " lastLoc ".")
        try ClickPointAndWait(lastX, lastY, 120)
        catch as e {
            SetStatus("Color Click repeat click error: " e.Message)
            return false
        }
        clickCount += 1
    }
}

CheckOCRLineFailRoutes(node, routeStartTick) {
    global Running
    failStartTick := A_TickCount
    attempt := 0
    SetStatus("OCR #" node.id " checking with per-line fail/break triggers: " FailLineSummary(node.id))
    Loop {
        if MaybeResetFailCheckTimer(node, &failStartTick, &attempt)
            SetStatus("Box #" node.id " fail/break timers reset to 0 for this loop-back.")
        attempt += 1
        if !Running || CancelNodeIfStopped(node)
            return false
        if CheckDisconnectRouteTimeout(node, routeStartTick, "OCR #" node.id)
            return false
        elapsed := Round((A_TickCount - failStartTick) / 1000, 1)
        try {
            text := ReadOCRNodeText(node)
            node.lastOCRText := text
            if OcrTextMatchesNode(node, text) {
                SetStatus("OCR #" node.id " detected: " node.targetText " on check " attempt " after " elapsed "s.")
                return true
            }
            SetStatus("OCR #" node.id " not found, check " attempt " after " elapsed "s. Routes: " FailLineSummary(node.id) ".")
        } catch as e {
            SetStatus("OCR #" node.id " error check " attempt " after " elapsed "s: " Shorten(e.Message, 90))
        }
        if FailLineTriggered(node, attempt, failStartTick, &desc) {
            SetStatus("OCR #" node.id " following red fail/break line(s): " desc ".")
            return false
        }
        Sleep(100)
    }
}

CheckOCRClickLineFailRoutes(node, routeStartTick) {
    global Running
    failStartTick := A_TickCount
    attempt := 0
    SetStatus("Text Click #" node.id " checking with per-line fail/break triggers: " FailLineSummary(node.id))
    Loop {
        if MaybeResetFailCheckTimer(node, &failStartTick, &attempt)
            SetStatus("Box #" node.id " fail/break timers reset to 0 for this loop-back.")
        attempt += 1
        if !Running || CancelNodeIfStopped(node)
            return false
        if CheckDisconnectRouteTimeout(node, routeStartTick, "Text Click #" node.id)
            return false
        elapsed := Round((A_TickCount - failStartTick) / 1000, 1)
        try {
            if FindOCRTextLocationInNode(node, &text, &fx, &fy, &matchText) {
                node.lastOCRText := text
                HideSpecialMarker()
                ShowSpecialMarker(fx, fy)
                SetStatus("Text Click #" node.id " found '" matchText "' at " fx "," fy " on check " attempt " after " elapsed "s. Clicking it.")
                Sleep(80)
                try ClickOCRFoundPoint(fx, fy)
                catch as e {
                    SetStatus("Text Click click error: " e.Message)
                    return false
                }
                if NodeContinueUntilNotFound(node)
                    return ContinueOCRClickUntilNotFound(node, routeStartTick)
                return true
            }
            node.lastOCRText := text
            SetStatus("Text Click #" node.id " not found, check " attempt " after " elapsed "s. Routes: " FailLineSummary(node.id) ".")
        } catch as e {
            SetStatus("Text Click #" node.id " error check " attempt " after " elapsed "s: " Shorten(e.Message, 90))
        }
        if FailLineTriggered(node, attempt, failStartTick, &desc) {
            SetStatus("Text Click #" node.id " following red fail/break line(s): " desc ".")
            return false
        }
        Sleep(100)
    }
}

CheckColorExactLineFailRoutes(node, routeStartTick, px, py, locText) {
    global Running
    failStartTick := A_TickCount
    attempt := 0
    SetStatus("Color Search #" node.id " checking with per-line fail/break triggers: " FailLineSummary(node.id))
    Loop {
        if MaybeResetFailCheckTimer(node, &failStartTick, &attempt)
            SetStatus("Box #" node.id " fail/break timers reset to 0 for this loop-back.")
        attempt += 1
        if !Running || CancelNodeIfStopped(node)
            return false
        if CheckDisconnectRouteTimeout(node, routeStartTick, "Color Search #" node.id)
            return false
        elapsed := Round((A_TickCount - failStartTick) / 1000, 1)
        try actual := SafePixelGetColor(px, py)
        catch
            actual := ""
        if ColorsClose(actual, node.colorHex, Round(Number(node.tolerance))) {
            SetStatus("Color Search #" node.id " matched at " locText " on check " attempt " after " elapsed "s. Saw " actual ".")
            return true
        }
        SetStatus("Color Search #" node.id " failed check " attempt " after " elapsed "s at " locText ". Routes: " FailLineSummary(node.id) ". Saw " actual ".")
        if FailLineTriggered(node, attempt, failStartTick, &desc) {
            SetStatus("Color Search #" node.id " following red fail/break line(s): " desc ".")
            return false
        }
        Sleep(100)
    }
}

CheckColorClientLineFailRoutes(node, routeStartTick, doClick := false) {
    global Running
    failStartTick := A_TickCount
    attempt := 0
    label := doClick ? "Color Click #" : "Color Search Client #"
    SetStatus(label node.id " checking with per-line fail/break triggers: " FailLineSummary(node.id))
    Loop {
        if MaybeResetFailCheckTimer(node, &failStartTick, &attempt)
            SetStatus("Box #" node.id " fail/break timers reset to 0 for this loop-back.")
        attempt += 1
        if !Running || CancelNodeIfStopped(node)
            return false
        if CheckDisconnectRouteTimeout(node, routeStartTick, label node.id)
            return false
        elapsed := Round((A_TickCount - failStartTick) / 1000, 1)
        HideSpecialMarker()
        if FindColorInRobloxClient(node, &fx, &fy, &locText) {
            if doClick {
                ShowSpecialMarker(fx, fy)
                SetStatus(label node.id " found " node.colorHex " at " locText " on check " attempt " after " elapsed "s. Clicking it.")
                Sleep(80)
                try ClickPointAndWait(fx, fy, 120)
                catch as e {
                    SetStatus(label node.id " click error: " e.Message)
                    return false
                }
                if NodeContinueUntilNotFound(node)
                    return ContinueColorClickUntilNotFound(node, routeStartTick)
                return true
            }
            SetStatus(label node.id " matched " node.colorHex " at " locText " on check " attempt " after " elapsed "s.")
            return true
        }
        SetStatus(label node.id " did not find " node.colorHex " on check " attempt " after " elapsed "s. Routes: " FailLineSummary(node.id) ".")
        if FailLineTriggered(node, attempt, failStartTick, &desc) {
            SetStatus(label node.id " following red fail/break line(s): " desc ".")
            return false
        }
        Sleep(100)
    }
}

CheckOCR(node) {
    global Running
    if (Trim(node.targetText) = "") {
        SetStatus("OCR #" node.id " has no text set. Right-click it and choose Edit OCR Text.")
        return false
    }

    routeStartTick := A_TickCount

    if HasFailLink(node.id) {
        if HasCustomFailLink(node.id)
            return CheckOCRLineFailRoutes(node, routeStartTick)
        if (FailCheckMode(node) = "seconds") {
            seconds := FailCheckSeconds(node)
            failStartTick := A_TickCount
            attempt := 0
            SetStatus("OCR #" node.id " checking up to " seconds "s before fail/break route...")
            Loop {
                if MaybeResetFailCheckTimer(node, &failStartTick, &attempt)
                    SetStatus("Box #" node.id " fail/break timer reset to 0 for this loop-back.")
                attempt += 1
                if !Running || CancelNodeIfStopped(node)
                    return false
                if CheckDisconnectRouteTimeout(node, routeStartTick, "OCR #" node.id)
                    return false
                elapsed := Round((A_TickCount - failStartTick) / 1000, 1)
                try {
                    text := ReadOCRNodeText(node)
                    node.lastOCRText := text
                    found := OcrTextMatchesNode(node, text)
                    if found {
                        SetStatus("OCR #" node.id " detected: " node.targetText " on check " attempt " (" elapsed "/" seconds "s).")
                        return true
                    }
                    SetStatus("OCR #" node.id " not found, check " attempt " (" elapsed "/" seconds "s). Saw: " OcrDisplayText(text, 80))
                } catch as e {
                    SetStatus("OCR #" node.id " error check " attempt " (" elapsed "/" seconds "s): " Shorten(e.Message, 90))
                }
                if FailCheckTimedOut(node, failStartTick)
                    break
                Sleep(100)
            }
            SetStatus("OCR #" node.id " failed after " seconds "s. Following red fail/break route if connected.")
            return false
        }

        limit := FailCheckLimit(node)
        Loop limit {
            if !Running || CancelNodeIfStopped(node)
                return false
            if CheckDisconnectRouteTimeout(node, routeStartTick, "OCR #" node.id)
                return false
            try {
                text := ReadOCRNodeText(node)
                node.lastOCRText := text
                found := OcrTextMatchesNode(node, text)
                if found {
                    SetStatus("OCR #" node.id " detected: " node.targetText " on check " A_Index "/" limit ".")
                    return true
                }
                SetStatus("OCR #" node.id " not found " A_Index "/" limit ". Saw: " OcrDisplayText(text, 80))
            } catch as e {
                SetStatus("OCR #" node.id " error " A_Index "/" limit ": " Shorten(e.Message, 90))
            }
            if (A_Index < limit)
                Sleep(100)
        }
        SetStatus("OCR #" node.id " failed after " limit " checks. Following red fail/break route if connected.")
        return false
    }

    checkCount := 0
    SetStatus("OCR #" node.id " waiting until it detects " OcrMatchModeText(node) ": " node.targetText)
    Loop {
        if !Running || CancelNodeIfStopped(node)
            return false
        if CheckDisconnectRouteTimeout(node, routeStartTick, "OCR #" node.id)
            return false
        try {
            text := ReadOCRNodeText(node)
            node.lastOCRText := text
            if OcrTextMatchesNode(node, text) {
                SetStatus("OCR #" node.id " detected: " node.targetText ". Continuing flow.")
                return true
            }
            checkCount += 1
            if (Mod(checkCount, 10) = 1)
                SetStatus("OCR #" node.id " still waiting. Saw: " OcrDisplayText(text, 80))
        } catch as e {
            checkCount += 1
            if (Mod(checkCount, 10) = 1)
                SetStatus("OCR #" node.id " waiting; OCR error: " Shorten(e.Message, 90))
        }
        Sleep(100)
    }
}


CheckOCRClick(node) {
    global Running
    if (Trim(node.targetText) = "") {
        SetStatus("Text Click #" node.id " has no text set. Right-click it and choose Edit OCR Text.")
        return false
    }

    routeStartTick := A_TickCount

    if HasFailLink(node.id) {
        if HasCustomFailLink(node.id)
            return CheckOCRClickLineFailRoutes(node, routeStartTick)
        if (FailCheckMode(node) = "seconds") {
            seconds := FailCheckSeconds(node)
            failStartTick := A_TickCount
            attempt := 0
            SetStatus("Text Click #" node.id " checking up to " seconds "s before fail/break route...")
            Loop {
                if MaybeResetFailCheckTimer(node, &failStartTick, &attempt)
                    SetStatus("Box #" node.id " fail/break timer reset to 0 for this loop-back.")
                attempt += 1
                if !Running || CancelNodeIfStopped(node)
                    return false
                if CheckDisconnectRouteTimeout(node, routeStartTick, "Text Click #" node.id)
                    return false
                elapsed := Round((A_TickCount - failStartTick) / 1000, 1)
                try {
                    if FindOCRTextLocationInNode(node, &text, &fx, &fy, &matchText) {
                        node.lastOCRText := text
                        HideSpecialMarker()
                        ShowSpecialMarker(fx, fy)
                        SetStatus("Text Click #" node.id " found '" matchText "' at " fx "," fy " on check " attempt " (" elapsed "/" seconds "s). Clicking it.")
                        Sleep(80)
                        try {
                            ClickOCRFoundPoint(fx, fy)
                        } catch as e {
                            SetStatus("Text Click click error: " e.Message)
                            return false
                        }
                        if NodeContinueUntilNotFound(node)
                            return ContinueOCRClickUntilNotFound(node, routeStartTick)
                        SetStatus("Text Click #" node.id " clicked. Continuing to next connected box...")
                        return true
                    }
                    node.lastOCRText := text
                    SetStatus("Text Click #" node.id " not found, check " attempt " (" elapsed "/" seconds "s). Saw: " OcrDisplayText(text, 80))
                } catch as e {
                    SetStatus("Text Click #" node.id " error check " attempt " (" elapsed "/" seconds "s): " Shorten(e.Message, 90))
                }
                if FailCheckTimedOut(node, failStartTick)
                    break
                Sleep(100)
            }
            SetStatus("Text Click #" node.id " failed after " seconds "s. Following red fail/break route if connected.")
            return false
        }

        limit := FailCheckLimit(node)
        Loop limit {
            if !Running || CancelNodeIfStopped(node)
                return false
            if CheckDisconnectRouteTimeout(node, routeStartTick, "Text Click #" node.id)
                return false
            try {
                if FindOCRTextLocationInNode(node, &text, &fx, &fy, &matchText) {
                    node.lastOCRText := text
                    HideSpecialMarker()
                    ShowSpecialMarker(fx, fy)
                    SetStatus("Text Click #" node.id " found '" matchText "' at " fx "," fy " on check " A_Index "/" limit ". Clicking it.")
                    Sleep(80)
                    try {
                        ClickOCRFoundPoint(fx, fy)
                    } catch as e {
                        SetStatus("Text Click click error: " e.Message)
                        return false
                    }
                    if NodeContinueUntilNotFound(node)
                        return ContinueOCRClickUntilNotFound(node, routeStartTick)
                    SetStatus("Text Click #" node.id " clicked. Continuing to next connected box...")
                    return true
                }
                node.lastOCRText := text
                SetStatus("Text Click #" node.id " not found " A_Index "/" limit ". Saw: " OcrDisplayText(text, 80))
            } catch as e {
                SetStatus("Text Click #" node.id " error " A_Index "/" limit ": " Shorten(e.Message, 90))
            }
            if (A_Index < limit)
                Sleep(100)
        }
        SetStatus("Text Click #" node.id " failed after " limit " checks. Following red fail/break route if connected.")
        return false
    }

    checkCount := 0
    SetStatus("Text Click #" node.id " waiting until it detects and clicks " OcrMatchModeText(node) ": " node.targetText)
    Loop {
        if !Running || CancelNodeIfStopped(node)
            return false
        if CheckDisconnectRouteTimeout(node, routeStartTick, "Text Click #" node.id)
            return false
        try {
            if FindOCRTextLocationInNode(node, &text, &fx, &fy, &matchText) {
                node.lastOCRText := text
                HideSpecialMarker()
                ShowSpecialMarker(fx, fy)
                SetStatus("Text Click #" node.id " found '" matchText "' at " fx "," fy ". Clicking it.")
                Sleep(80)
                try {
                    ClickOCRFoundPoint(fx, fy)
                } catch as e {
                    SetStatus("Text Click click error: " e.Message)
                    return false
                }
                if NodeContinueUntilNotFound(node)
                    return ContinueOCRClickUntilNotFound(node, routeStartTick)
                SetStatus("Text Click #" node.id " clicked. Continuing to next connected box...")
                return true
            }
            node.lastOCRText := text
            checkCount += 1
            if (Mod(checkCount, 10) = 1)
                SetStatus("Text Click #" node.id " still waiting. Saw: " OcrDisplayText(text, 80))
        } catch as e {
            checkCount += 1
            if (Mod(checkCount, 10) = 1)
                SetStatus("Text Click #" node.id " waiting; OCR error: " Shorten(e.Message, 90))
        }
        Sleep(100)
    }
}


CheckColor(node) {
    global Running

    hex := NormalizeHex(node.colorHex, false)
    if (hex = "") {
        SetStatus("Color Search #" node.id " has no valid color. Right-click it and choose Pick Color + Exact Location or Edit Color.")
        return false
    }
    if !ResolveColorPoint(node, &px, &py, &locText) {
        SetStatus("Color Search #" node.id " has no saved coordinate. Right-click it and choose Pick Color + Exact Location.")
        return false
    }

    routeStartTick := A_TickCount

    if HasFailLink(node.id) {
        if HasCustomFailLink(node.id)
            return CheckColorExactLineFailRoutes(node, routeStartTick, px, py, locText)
        if (FailCheckMode(node) = "seconds") {
            seconds := FailCheckSeconds(node)
            failStartTick := A_TickCount
            attempt := 0
            SetStatus("Color Search #" node.id " checking up to " seconds "s before fail/break route...")
            Loop {
                if MaybeResetFailCheckTimer(node, &failStartTick, &attempt)
                    SetStatus("Box #" node.id " fail/break timer reset to 0 for this loop-back.")
                attempt += 1
                if !Running || CancelNodeIfStopped(node)
                    return false
                if CheckDisconnectRouteTimeout(node, routeStartTick, "Color Search #" node.id)
                    return false
                elapsed := Round((A_TickCount - failStartTick) / 1000, 1)
                try actual := SafePixelGetColor(px, py)
                catch {
                    actual := ""
                }
                if ColorsClose(actual, node.colorHex, Round(Number(node.tolerance))) {
                    SetStatus("Color Search #" node.id " matched at " locText " on check " attempt " (" elapsed "/" seconds "s). Saw " actual ".")
                    return true
                }
                SetStatus("Color Search #" node.id " failed check " attempt " (" elapsed "/" seconds "s) at " locText ". Saw " actual ".")
                if FailCheckTimedOut(node, failStartTick)
                    break
                Sleep(100)
            }
            SetStatus("Color Search #" node.id " failed after " seconds "s. Following red fail/break route if connected.")
            return false
        }

        limit := FailCheckLimit(node)
        Loop limit {
            if !Running || CancelNodeIfStopped(node)
                return false
            if CheckDisconnectRouteTimeout(node, routeStartTick, "Color Search #" node.id)
                return false
            try actual := SafePixelGetColor(px, py)
            catch {
                actual := ""
            }
            if ColorsClose(actual, node.colorHex, Round(Number(node.tolerance))) {
                SetStatus("Color Search #" node.id " matched at " locText " on check " A_Index "/" limit ". Saw " actual ".")
                return true
            }
            SetStatus("Color Search #" node.id " failed " A_Index "/" limit " at " locText ". Saw " actual ".")
            if (A_Index < limit)
                Sleep(100)
        }
        SetStatus("Color Search #" node.id " failed after " limit " checks. Following red fail/break route if connected.")
        return false
    }

    checkCount := 0
    SetStatus("Color Search #" node.id " waiting at " locText " for " node.colorHex "...")
    Loop {
        if !Running || CancelNodeIfStopped(node) {
            SetStatus("Color Search #" node.id " wait stopped.")
            return false
        }
        if CheckDisconnectRouteTimeout(node, routeStartTick, "Color Search #" node.id)
            return false
        try actual := SafePixelGetColor(px, py)
        catch {
            actual := ""
        }
        if ColorsClose(actual, node.colorHex, Round(Number(node.tolerance))) {
            SetStatus("Color Search #" node.id " matched at " locText ". Saw " actual ". Continuing flow.")
            return true
        }
        checkCount += 1
        if (Mod(checkCount, 10) = 1)
            SetStatus("Color Search #" node.id " still waiting at " locText ". Saw " actual ".")
        Sleep(100)
    }
}


CheckColorClient(node) {
    global Running

    hex := NormalizeHex(node.colorHex, false)
    if (hex = "") {
        SetStatus("Color Search Client #" node.id " has no valid color. Right-click it and choose Pick Color or Edit Color.")
        return false
    }

    routeStartTick := A_TickCount

    if HasFailLink(node.id) {
        if HasCustomFailLink(node.id)
            return CheckColorClientLineFailRoutes(node, routeStartTick, false)
        if (FailCheckMode(node) = "seconds") {
            seconds := FailCheckSeconds(node)
            failStartTick := A_TickCount
            attempt := 0
            SetStatus("Color Search Client #" node.id " scanning up to " seconds "s before fail/break route...")
            Loop {
                if MaybeResetFailCheckTimer(node, &failStartTick, &attempt)
                    SetStatus("Box #" node.id " fail/break timer reset to 0 for this loop-back.")
                attempt += 1
                if !Running || CancelNodeIfStopped(node)
                    return false
                if CheckDisconnectRouteTimeout(node, routeStartTick, "Color Search Client #" node.id)
                    return false
                elapsed := Round((A_TickCount - failStartTick) / 1000, 1)
                if FindColorInRobloxClient(node, &fx, &fy, &locText) {
                    SetStatus("Color Search Client #" node.id " matched " node.colorHex " at " locText " on check " attempt " (" elapsed "/" seconds "s).")
                    return true
                }
                SetStatus("Color Search Client #" node.id " did not find " node.colorHex " on check " attempt " (" elapsed "/" seconds "s).")
                if FailCheckTimedOut(node, failStartTick)
                    break
                Sleep(100)
            }
            SetStatus("Color Search Client #" node.id " failed after " seconds "s. Following red fail/break route if connected.")
            return false
        }

        limit := FailCheckLimit(node)
        Loop limit {
            if !Running || CancelNodeIfStopped(node)
                return false
            if CheckDisconnectRouteTimeout(node, routeStartTick, "Color Search Client #" node.id)
                return false
            if FindColorInRobloxClient(node, &fx, &fy, &locText) {
                SetStatus("Color Search Client #" node.id " matched " node.colorHex " at " locText " on check " A_Index "/" limit ".")
                return true
            }
            SetStatus("Color Search Client #" node.id " did not find " node.colorHex " on check " A_Index "/" limit ".")
            if (A_Index < limit)
                Sleep(100)
        }
        SetStatus("Color Search Client #" node.id " failed after " limit " checks. Following red fail/break route if connected.")
        return false
    }

    checkCount := 0
    SetStatus("Color Search Client #" node.id " scanning entire Roblox client for " node.colorHex "...")
    Loop {
        if !Running || CancelNodeIfStopped(node) {
            SetStatus("Color Search Client #" node.id " wait stopped.")
            return false
        }
        if CheckDisconnectRouteTimeout(node, routeStartTick, "Color Search Client #" node.id)
            return false
        if FindColorInRobloxClient(node, &fx, &fy, &locText) {
            SetStatus("Color Search Client #" node.id " matched " node.colorHex " at " locText ". Continuing flow.")
            return true
        }
        checkCount += 1
        if (Mod(checkCount, 10) = 1)
            SetStatus("Color Search Client #" node.id " still scanning Roblox client for " node.colorHex "...")
        Sleep(100)
    }
}


CheckColorClick(node) {
    global Running

    hex := NormalizeHex(node.colorHex, false)
    if (hex = "") {
        SetStatus("Color Click #" node.id " has no valid color. Right-click it and choose Pick Color or Edit Color.")
        return false
    }

    routeStartTick := A_TickCount

    if HasFailLink(node.id) {
        if HasCustomFailLink(node.id)
            return CheckColorClientLineFailRoutes(node, routeStartTick, true)
        if (FailCheckMode(node) = "seconds") {
            seconds := FailCheckSeconds(node)
            failStartTick := A_TickCount
            attempt := 0
            SetStatus("Color Click #" node.id " scanning up to " seconds "s before fail/break route...")
            Loop {
                if MaybeResetFailCheckTimer(node, &failStartTick, &attempt)
                    SetStatus("Box #" node.id " fail/break timer reset to 0 for this loop-back.")
                attempt += 1
                if !Running || CancelNodeIfStopped(node)
                    return false
                if CheckDisconnectRouteTimeout(node, routeStartTick, "Color Click #" node.id)
                    return false
                elapsed := Round((A_TickCount - failStartTick) / 1000, 1)
                HideSpecialMarker()
                if FindColorInRobloxClient(node, &fx, &fy, &locText) {
                    ShowSpecialMarker(fx, fy)
                    SetStatus("Color Click #" node.id " found " node.colorHex " at " locText " on check " attempt " (" elapsed "/" seconds "s). Clicking it.")
                    Sleep(80)
                    try ClickPointAndWait(fx, fy, 120)
                    catch as e {
                        SetStatus("Color Click click error: " e.Message)
                        return false
                    }
                    Sleep(120)
                    if NodeContinueUntilNotFound(node)
                        return ContinueColorClickUntilNotFound(node, routeStartTick)
                    return true
                }
                SetStatus("Color Click #" node.id " did not find " node.colorHex " on check " attempt " (" elapsed "/" seconds "s).")
                if FailCheckTimedOut(node, failStartTick)
                    break
                Sleep(100)
            }
            SetStatus("Color Click #" node.id " failed after " seconds "s. Following red fail/break route if connected.")
            return false
        }

        limit := FailCheckLimit(node)
        Loop limit {
            if !Running || CancelNodeIfStopped(node)
                return false
            if CheckDisconnectRouteTimeout(node, routeStartTick, "Color Click #" node.id)
                return false
            HideSpecialMarker()
            if FindColorInRobloxClient(node, &fx, &fy, &locText) {
                ShowSpecialMarker(fx, fy)
                SetStatus("Color Click #" node.id " found " node.colorHex " at " locText " on check " A_Index "/" limit ". Clicking it.")
                Sleep(80)
                try ClickPointAndWait(fx, fy, 120)
                catch as e {
                    SetStatus("Color Click click error: " e.Message)
                    return false
                }
                Sleep(120)
                if NodeContinueUntilNotFound(node)
                    return ContinueColorClickUntilNotFound(node, routeStartTick)
                return true
            }
            SetStatus("Color Click #" node.id " did not find " node.colorHex " on check " A_Index "/" limit ".")
            if (A_Index < limit)
                Sleep(100)
        }
        SetStatus("Color Click #" node.id " failed after " limit " checks. Following red fail/break route if connected.")
        return false
    }

    checkCount := 0
    SetStatus("Color Click #" node.id " scanning Roblox client for " node.colorHex " then clicking it...")
    Loop {
        if !Running || CancelNodeIfStopped(node) {
            SetStatus("Color Click #" node.id " wait stopped.")
            return false
        }
        if CheckDisconnectRouteTimeout(node, routeStartTick, "Color Click #" node.id)
            return false
        HideSpecialMarker()
        if FindColorInRobloxClient(node, &fx, &fy, &locText) {
            ShowSpecialMarker(fx, fy)
            SetStatus("Color Click #" node.id " found " node.colorHex " at " locText ". Clicking it.")
            Sleep(80)
            try ClickPointAndWait(fx, fy, 120)
            catch as e {
                SetStatus("Color Click click error: " e.Message)
                return false
            }
            Sleep(120)
            if NodeContinueUntilNotFound(node)
                return ContinueColorClickUntilNotFound(node, routeStartTick)
            return true
        }
        checkCount += 1
        if (Mod(checkCount, 10) = 1)
            SetStatus("Color Click #" node.id " still scanning Roblox client for " node.colorHex "...")
        Sleep(100)
    }
}



FindColorInRobloxClient(node, &fx, &fy, &locText) {
    if !GetRobloxClientRect(&x, &y, &w, &h) {
        locText := "Roblox client not found"
        return false
    }

    x1 := Round(x), y1 := Round(y), x2 := Round(x + w - 1), y2 := Round(y + h - 1)
    hex := NormalizeHex(node.colorHex, false)
    if (hex = "")
        return false

    tol := Round(Number(node.tolerance))
    colorRGB := Integer("0x" hex)
    colorBGR := RGBtoBGR(colorRGB)

    BeginScreenRead()
    try {
        try {
            if PixelSearch(&fx, &fy, x1, y1, x2, y2, colorRGB, tol) {
                locText := "Roblox client " Round(fx - x) "," Round(fy - y) " / screen " fx "," fy
                return true
            }
        } catch {
        }

        try {
            if PixelSearch(&fx, &fy, x1, y1, x2, y2, colorBGR, tol) {
                locText := "Roblox client " Round(fx - x) "," Round(fy - y) " / screen " fx "," fy
                return true
            }
        } catch {
        }

        return false
    } finally {
        EndScreenRead()
    }
}


FindHexInRect(hexValue, tol, x1, y1, x2, y2, &fx, &fy) {
    hex := NormalizeHex(hexValue, false)
    if (hex = "")
        return false
    colorRGB := Integer("0x" hex)
    colorBGR := RGBtoBGR(colorRGB)
    tol := Round(Number(tol))

    BeginScreenRead()
    try {
        try {
            if PixelSearch(&fx, &fy, Round(x1), Round(y1), Round(x2), Round(y2), colorRGB, tol)
                return true
        } catch {
        }

        try {
            if PixelSearch(&fx, &fy, Round(x1), Round(y1), Round(x2), Round(y2), colorBGR, tol)
                return true
        } catch {
        }

        return false
    } finally {
        EndScreenRead()
    }
}

FindHexInRobloxClient(hexValue, tol, &fx, &fy, &locText := "") {
    if !GetRobloxClientRect(&x, &y, &w, &h) {
        locText := "Roblox client not found"
        return false
    }
    ok := FindHexInRect(hexValue, tol, x, y, x + w - 1, y + h - 1, &fx, &fy)
    if ok
        locText := "Roblox client " Round(fx - x) "," Round(fy - y) " / screen " fx "," fy
    return ok
}

CheckSpecialColorNode(node) {
    global Running, specialColorRegionGui, SpecialColorRegionVisible

    if HasFailLink(node.id)
        return CheckSpecialColorNodeLimited(node)

    if (node.specialRunning)
        return false
    node.specialRunning := true

    wasRegionVisible := false
    try {
        firstHex := NormalizeHex(node.colorHex, true)
        secondHex := NormalizeHex(node.specialColor2Hex, true)
        if (firstHex = "") {
            SetStatus("Special Color #" node.id " has no valid FIRST color. Right-click it and pick the first color.")
            return false
        }
        if (secondHex = "") {
            SetStatus("Special Color #" node.id " has no valid SECOND color. Right-click it and pick the second color.")
            return false
        }

        SyncActiveSpecialColorRegion()
        wasRegionVisible := SpecialColorRegionVisible
        if wasRegionVisible {
            try specialColorRegionGui.Hide()
            Sleep(60)
        }

        routeStartTick := A_TickCount
        SetStatus("Special Color #" node.id ": waiting for FIRST color " firstHex " anywhere in Roblox client...")
        checkCount := 0
        Loop {
            if !Running || CancelNodeIfStopped(node)
                return false
            if CheckDisconnectRouteTimeout(node, routeStartTick, "Color Click & Click #" node.id)
                return false
            HideSpecialMarker()
            if FindHexInRobloxClient(firstHex, node.tolerance, &fx, &fy, &locText) {
                ShowSpecialMarker(fx, fy)
                SetStatus("Special Color #" node.id ": FIRST color found at " locText ".")
                break
            }
            checkCount += 1
            if (Mod(checkCount, 10) = 1)
                SetStatus("Special Color #" node.id ": still waiting for FIRST color " firstHex " in Roblox client...")
            Sleep(100)
        }

        delayMs := Round(Max(0, Number(node.specialDelay)) * 1000)
        if (delayMs > 0) {
            SetStatus("Special Color #" node.id ": first color found. Waiting " node.specialDelay "s before region check...")
            waited := 0
            while (waited < delayMs) {
                if !Running
                    return false
                step := Min(100, delayMs - waited)
                Sleep(step)
                waited += step
            }
        }

        SetStatus("Special Color #" node.id ": waiting for SECOND color " secondHex " inside region...")
        checkCount := 0
        Loop {
            if !Running || CancelNodeIfStopped(node)
                return false
            if CheckDisconnectRouteTimeout(node, routeStartTick, "Color Click & Click #" node.id)
                return false
            HideSpecialMarker()
            ToolTip()
            ResolveSpecialRegion(node, &srx, &sry, &srw, &srh, &regionLoc)
            x1 := Round(srx), y1 := Round(sry)
            x2 := Round(srx + srw - 1)
            y2 := Round(sry + srh - 1)
            if FindHexInRect(secondHex, node.tolerance, x1, y1, x2, y2, &fx2, &fy2) {
                ShowSpecialMarker(fx2, fy2)
                SetStatus("Special Color #" node.id ": SECOND color found at " fx2 "," fy2 ". Waiting fixed 2s, then rechecking exact click coordinate...")

                waited2 := 0
                while (waited2 < 2000) {
                    if !Running
                        return false
                    step2 := Min(100, 2000 - waited2)
                    Sleep(step2)
                    waited2 += step2
                }

                SetStatus("Special Color #" node.id ": rechecking SECOND color in same region for exact click...")
                recheckCount := 0
                Loop {
                    if !Running
                        return false
                    HideSpecialMarker()
                    ToolTip()
                    ResolveSpecialRegion(node, &srx, &sry, &srw, &srh, &regionLoc)
                    x1 := Round(srx), y1 := Round(sry)
                    x2 := Round(srx + srw - 1)
                    y2 := Round(sry + srh - 1)
                    if FindHexInRect(secondHex, node.tolerance, x1, y1, x2, y2, &fx3, &fy3) {
                        ShowSpecialMarker(fx3, fy3)
                        SetStatus("Special Color #" node.id ": SECOND color re-found at exact screen " fx3 "," fy3 ". Clicking it now.")
                        Sleep(80)
                        try ClickPointAndWait(fx3, fy3, 120)
                        catch as clickErr {
                            SetStatus("Special Color #" node.id ": click error: " clickErr.Message)
                            return false
                        }
                        Sleep(120)
                        return true
                    }
                    recheckCount += 1
                    if (Mod(recheckCount, 10) = 1)
                        SetStatus("Special Color #" node.id ": waiting for SECOND color again after fixed 2s...")
                    Sleep(100)
                }
            }
            checkCount += 1
            if (Mod(checkCount, 10) = 1)
                SetStatus("Special Color #" node.id ": still waiting for SECOND color " secondHex " inside region...")
            Sleep(100)
        }
    } catch as e {
        SetStatus("Special Color #" node.id " error: " Shorten(e.Message, 90))
        return false
    } finally {
        if wasRegionVisible
            try specialColorRegionGui.Show("NoActivate")
        node.specialRunning := false
    }
}

CheckSpecialColorNodeLimited(node) {
    global Running, specialColorRegionGui, SpecialColorRegionVisible

    if (node.specialRunning)
        return false
    node.specialRunning := true

    wasRegionVisible := false
    try {
        firstHex := NormalizeHex(node.colorHex, true)
        secondHex := NormalizeHex(node.specialColor2Hex, true)
        if (firstHex = "") {
            SetStatus("Special Color #" node.id " has no valid FIRST color. Right-click it and pick the first color.")
            return false
        }
        if (secondHex = "") {
            SetStatus("Special Color #" node.id " has no valid SECOND color. Right-click it and pick the second color.")
            return false
        }

        routeStartTick := A_TickCount
        SyncActiveSpecialColorRegion()
        wasRegionVisible := SpecialColorRegionVisible
        if wasRegionVisible {
            try specialColorRegionGui.Hide()
            Sleep(60)
        }

        useSeconds := FailCheckMode(node) = "seconds"
        limit := FailCheckLimit(node)
        seconds := FailCheckSeconds(node)
        limitText := useSeconds ? (seconds "s") : (limit " checks")

        SetStatus("Special Color #" node.id ": checking FIRST color up to " limitText " before fail/break route...")
        firstFound := false
        failStartTick := A_TickCount
        attempt := 0
        Loop {
            attempt += 1
            if !Running || CancelNodeIfStopped(node)
                return false
            if CheckDisconnectRouteTimeout(node, routeStartTick, "Color Click & Click #" node.id)
                return false
            HideSpecialMarker()
            elapsed := Round((A_TickCount - failStartTick) / 1000, 1)
            if FindHexInRobloxClient(firstHex, node.tolerance, &fx, &fy, &locText) {
                ShowSpecialMarker(fx, fy)
                progress := useSeconds ? (elapsed "/" seconds "s") : (attempt "/" limit)
                SetStatus("Special Color #" node.id ": FIRST color found at " locText " on check " progress ".")
                firstFound := true
                break
            }
            progress := useSeconds ? (elapsed "/" seconds "s") : (attempt "/" limit)
            SetStatus("Special Color #" node.id ": FIRST color not found " progress ".")
            if (useSeconds ? FailCheckTimedOut(node, failStartTick) : (attempt >= limit))
                break
            Sleep(100)
        }
        if !firstFound {
            SetStatus("Special Color #" node.id ": FIRST color failed after " limitText ". Following fail/break route.")
            return false
        }

        delayMs := Round(Max(0, Number(node.specialDelay)) * 1000)
        if (delayMs > 0) {
            SetStatus("Special Color #" node.id ": first color found. Waiting " node.specialDelay "s before region check...")
            waited := 0
            while (waited < delayMs) {
                if !Running || CancelNodeIfStopped(node)
                    return false
                if CheckDisconnectRouteTimeout(node, routeStartTick, "Color Click & Click #" node.id)
                    return false
                step := Min(100, delayMs - waited)
                Sleep(step)
                waited += step
            }
        }

        SetStatus("Special Color #" node.id ": checking SECOND color in region up to " limitText "...")
        secondFound := false
        failStartTick := A_TickCount
        attempt := 0
        Loop {
            attempt += 1
            if !Running || CancelNodeIfStopped(node)
                return false
            if CheckDisconnectRouteTimeout(node, routeStartTick, "Color Click & Click #" node.id)
                return false
            HideSpecialMarker()
            ToolTip()
            ResolveSpecialRegion(node, &srx, &sry, &srw, &srh, &regionLoc)
            x1 := Round(srx), y1 := Round(sry)
            x2 := Round(srx + srw - 1)
            y2 := Round(sry + srh - 1)
            elapsed := Round((A_TickCount - failStartTick) / 1000, 1)
            if FindHexInRect(secondHex, node.tolerance, x1, y1, x2, y2, &fx2, &fy2) {
                ShowSpecialMarker(fx2, fy2)
                progress := useSeconds ? (elapsed "/" seconds "s") : (attempt "/" limit)
                SetStatus("Special Color #" node.id ": SECOND color found at " fx2 "," fy2 " on check " progress ". Waiting fixed 2s, then rechecking...")
                secondFound := true
                break
            }
            progress := useSeconds ? (elapsed "/" seconds "s") : (attempt "/" limit)
            SetStatus("Special Color #" node.id ": SECOND color not found " progress ".")
            if (useSeconds ? FailCheckTimedOut(node, failStartTick) : (attempt >= limit))
                break
            Sleep(100)
        }
        if !secondFound {
            SetStatus("Special Color #" node.id ": SECOND color failed after " limitText ". Following fail/break route.")
            return false
        }

        waited2 := 0
        while (waited2 < 2000) {
            if !Running || CancelNodeIfStopped(node)
                return false
            if CheckDisconnectRouteTimeout(node, routeStartTick, "Color Click & Click #" node.id)
                return false
            step2 := Min(100, 2000 - waited2)
            Sleep(step2)
            waited2 += step2
        }

        SetStatus("Special Color #" node.id ": rechecking SECOND color up to " limitText " for exact click...")
        failStartTick := A_TickCount
        attempt := 0
        Loop {
            attempt += 1
            if !Running || CancelNodeIfStopped(node)
                return false
            if CheckDisconnectRouteTimeout(node, routeStartTick, "Color Click & Click #" node.id)
                return false
            HideSpecialMarker()
            ToolTip()
            ResolveSpecialRegion(node, &srx, &sry, &srw, &srh, &regionLoc)
            x1 := Round(srx), y1 := Round(sry)
            x2 := Round(srx + srw - 1)
            y2 := Round(sry + srh - 1)
            elapsed := Round((A_TickCount - failStartTick) / 1000, 1)
            if FindHexInRect(secondHex, node.tolerance, x1, y1, x2, y2, &fx3, &fy3) {
                ShowSpecialMarker(fx3, fy3)
                progress := useSeconds ? (elapsed "/" seconds "s") : (attempt "/" limit)
                SetStatus("Special Color #" node.id ": SECOND color re-found at " fx3 "," fy3 " on check " progress ". Clicking it now.")
                Sleep(80)
                try ClickPointAndWait(fx3, fy3, 120)
                catch as clickErr {
                    SetStatus("Special Color #" node.id ": click error: " clickErr.Message)
                    return false
                }
                Sleep(120)
                return true
            }
            progress := useSeconds ? (elapsed "/" seconds "s") : (attempt "/" limit)
            SetStatus("Special Color #" node.id ": recheck failed " progress ".")
            if (useSeconds ? FailCheckTimedOut(node, failStartTick) : (attempt >= limit))
                break
            Sleep(100)
        }

        SetStatus("Special Color #" node.id ": recheck failed after " limitText ". Following fail/break route.")
        return false
    } catch as e {
        SetStatus("Special Color #" node.id " error: " Shorten(e.Message, 90))
        return false
    } finally {
        if wasRegionVisible
            try specialColorRegionGui.Show("NoActivate")
        node.specialRunning := false
    }
}


TestSpecialColorNode2(id) {
    global Nodes, mainGui, specialColorRegionGui, SpecialColorRegionVisible
    if !Nodes.Has(id)
        return
    node := Nodes[id]
    SyncActiveSpecialColorRegion()
    firstHex := NormalizeHex(node.colorHex, true)
    secondHex := NormalizeHex(node.specialColor2Hex, true)
    if (firstHex = "" || secondHex = "") {
        MsgBox("Set both colors first. Right-click the Special Color box and pick FIRST and SECOND colors.", "Special Color Test")
        return
    }

    wasRegionVisible := SpecialColorRegionVisible
    try mainGui.Hide()
    if wasRegionVisible
        try specialColorRegionGui.Hide()
    Sleep(120)

    firstFound := FindHexInRobloxClient(firstHex, node.tolerance, &fx1, &fy1, &locText)
    ResolveSpecialRegion(node, &srx, &sry, &srw, &srh, &regionLoc)
    x1 := Round(srx), y1 := Round(sry)
    x2 := Round(srx + srw - 1)
    y2 := Round(sry + srh - 1)
    secondFound := FindHexInRect(secondHex, node.tolerance, x1, y1, x2, y2, &fx2, &fy2)

    msg := "Special Color #" id " test:`n`n"
    msg .= "FIRST color " firstHex " in Roblox client: " (firstFound ? "FOUND at " fx1 "," fy1 : "not found") "`n"
    msg .= "SECOND color " secondHex " in region " x1 "," y1 " " (x2 - x1 + 1) "x" (y2 - y1 + 1) ": " (secondFound ? "FOUND at " fx2 "," fy2 : "not found")
    MsgBox(msg, "Special Color Test")

    HideSpecialMarker()
    if wasRegionVisible
        try specialColorRegionGui.Show("NoActivate")
    try mainGui.Show()
    SetStatus("Special Color test finished.")
}

ColorsClose(actual, target, tol) {
    a := NormalizeHex(actual, false)
    t := NormalizeHex(target, false)
    if (a = "" || t = "")
        return false
    ar := ("0x" SubStr(a, 1, 2)) + 0
    ag := ("0x" SubStr(a, 3, 2)) + 0
    ab := ("0x" SubStr(a, 5, 2)) + 0
    tr := ("0x" SubStr(t, 1, 2)) + 0
    tg := ("0x" SubStr(t, 3, 2)) + 0
    tb := ("0x" SubStr(t, 5, 2)) + 0
    return Abs(ar - tr) <= tol && Abs(ag - tg) <= tol && Abs(ab - tb) <= tol
}

NormalizeSendKeyName(keyName) {
    keyName := Trim(keyName)
    if (keyName = "")
        return "Space"
    return keyName
}

DoKeyPress(node) {
    keyName := NormalizeSendKeyName(node.keyName)
    count := Max(1, Min(200, Round(Number(node.keyCount))))
    delay := Max(0, Min(60000, Round(Number(node.keyDelayMs))))
    pressMs := Max(1, Min(10000, Round(Number(node.keyPressMs))))
    SetStatus("Key Press #" node.id ": pressing " keyName " x" count " hold " pressMs "ms.")
    try {
        Loop count {
            SendEvent("{" keyName " down}")
            Sleep(pressMs)
            SendEvent("{" keyName " up}")
            if (A_Index < count && delay > 0)
                Sleep(delay)
        }
        return true
    } catch as e {
        SetStatus("Key Press error: " e.Message)
        return false
    }
}


JoinPlaceLabel(node) {
    place := Trim(node.joinPlaceId)
    if (place = "")
        place := "set place/link"
    closeText := node.joinCloseFirst ? "`nClose first: ON" : "`nClose first: OFF"
    switch node.joinCodeType {
        case "LinkCode":
            return "Place: " place "`nPrivate linkcode" closeText
        case "ShareCode":
            return "Share server link" closeText
        case "CustomDeeplink":
            return "Custom roblox:// link" closeText
        default:
            return "Place: " place "`nPublic server" closeText
    }
}

EditJoinPlace(id) {
    global Nodes
    if !Nodes.Has(id)
        return
    node := Nodes[id]
    help := "Paste one of these:`n`n- Place ID, e.g. 1537690962`n- Roblox game link`n- Private server link with privateServerLinkCode`n- Share server link`n- roblox:// deeplink"
    defaultText := node.joinInput != "" ? node.joinInput : node.joinPlaceId
    res := InputBox(help, "Edit Join Deeplink #" id, "w520 h260", defaultText)
    if (res.Result != "OK")
        return
    raw := Trim(res.Value)
    if (raw = "") {
        MsgBox("Join input cannot be empty.", "Join Deeplink")
        return
    }
    if !ParseJoinInput(raw, &placeId, &codeType, &serverCode, &display) {
        MsgBox("Could not understand that link/place ID.`n`nAccepted examples:`n1537690962`nhttps://www.roblox.com/games/1537690962/...`nhttps://www.roblox.com/games/1537690962/?privateServerLinkCode=...`nhttps://www.roblox.com/share?code=...&type=Server", "Join Deeplink")
        return
    }
    node.joinInput := raw
    node.joinPlaceId := placeId
    node.joinCodeType := codeType
    node.joinServerCode := serverCode
    UpdateNodeLabel(id)
    SetStatus("Join Place #" id " set to " display ".")
}

ToggleJoinCloseFirst(id) {
    global Nodes
    if !Nodes.Has(id)
        return
    node := Nodes[id]
    node.joinCloseFirst := node.joinCloseFirst ? 0 : 1
    UpdateNodeLabel(id)
    SetStatus("Join Place #" id " close Roblox first: " (node.joinCloseFirst ? "ON" : "OFF") ".")
}

TestJoinPlaceNow(id) {
    global Nodes
    if !Nodes.Has(id)
        return
    DoJoinPlace(Nodes[id])
}

ParseJoinInput(raw, &placeId, &codeType, &serverCode, &display) {
    raw := Trim(raw)
    placeId := "1537690962"
    codeType := "None"
    serverCode := ""
    display := raw

    if RegExMatch(raw, "i)^roblox://", &m) {
        placeId := ""
        codeType := "CustomDeeplink"
        serverCode := raw
        display := "custom roblox deeplink"
        return true
    }

    if RegExMatch(raw, "i)^\d+$", &m) {
        placeId := raw
        codeType := "None"
        display := "place " placeId
        return true
    }

    if RegExMatch(raw, "i)roblox\.com/(?:[a-z]{2}/)?games/(?<place>\d+)", &m) {
        placeId := m.place
        if RegExMatch(raw, "i)privateServerLinkCode=(?<code>[A-Za-z0-9]{32})", &pc) {
            codeType := "LinkCode"
            serverCode := pc.code
            display := "private server for place " placeId
        } else {
            codeType := "None"
            display := "public place " placeId
        }
        return true
    }

    if RegExMatch(raw, "i)roblox\.com/share\?code=(?<code>[A-Za-z0-9]{32})&type=Server", &m) {
        placeId := ""
        codeType := "ShareCode"
        serverCode := m.code
        display := "share server link"
        return true
    }

    if RegExMatch(raw, "i)privateServerLinkCode=(?<code>[A-Za-z0-9]{32})", &m) {
        codeType := "LinkCode"
        serverCode := m.code
        display := "private linkcode for default place " placeId
        return true
    }

    return false
}

BuildJoinDeeplink(node) {
    place := Trim(node.joinPlaceId)
    code := Trim(node.joinServerCode)
    switch node.joinCodeType {
        case "CustomDeeplink":
            return code
        case "ShareCode":
            if (code = "")
                throw Error("Share code is empty.")
            return "roblox://navigation/share_links?code=" code "&type=Server"
        case "LinkCode":
            if (place = "")
                place := "1537690962"
            if (code = "")
                throw Error("Private server link code is empty.")
            return "roblox://placeID=" place "&linkcode=" code
        default:
            if (place = "")
                throw Error("Place ID is empty.")
            return "roblox://placeID=" place
    }
}

CloseRobloxSoftForJoin() {
    hwnd := GetRobloxHwnd()
    if (!hwnd)
        return
    try WinActivate("ahk_id " hwnd)
    Sleep(250)
    try WinClose("ahk_id " hwnd)
    Sleep(1200)
}

DoJoinPlace(node) {
    try {
        deepLink := BuildJoinDeeplink(node)
        if (node.joinCloseFirst)
            CloseRobloxSoftForJoin()
        SetStatus("Join Place #" node.id ": opening " JoinPlaceLabel(node))
        Run(deepLink)
        return true
    } catch as e {
        SetStatus("Join Place error: " Shorten(e.Message, 120))
        return false
    }
}


DoCameraRotate(node) {
    if (node.cameraStartX = "" || node.cameraStartY = "" || node.cameraEndX = "" || node.cameraEndY = "") {
        SetStatus("Camera Rotate #" node.id " has no points. Right-click it and choose Edit Points.")
        return false
    }

    sx := Round(Number(node.cameraStartX))
    sy := Round(Number(node.cameraStartY))
    ex := Round(Number(node.cameraEndX))
    ey := Round(Number(node.cameraEndY))
    dragMs := Round(Number(node.cameraDragMs))
    dragMs := Max(1, Min(5000, dragMs))

    ; Roblox camera dragging locks/hooks the cursor.
    ; The end point is used as relative mouse movement delta, not an absolute cursor destination.
    dx := ex - sx
    dy := ey - sy

    SetStatus("Camera Rotate #" node.id ": right-hold relative mouse move dx=" dx ", dy=" dy " over " dragMs "ms.")
    HideStatusOverlay()

    try {
        try ActivateRoblox()
        catch {
        }

        ; Put cursor at start point only once.
        try SendEvent("{Click " sx " " sy " 0}")
        try DllCall("SetCursorPos", "Int", sx, "Int", sy)
        Sleep(45)

        SendEvent("{RButton Down}")
        Sleep(35)

        ; Send relative mouse movement while right button is held.
        ; MOUSEEVENTF_MOVE = 0x0001.
        steps := Max(1, Min(60, Round(dragMs / 12)))
        stepDelay := Max(1, Round(dragMs / steps))
        sentX := 0
        sentY := 0

        Loop steps {
            targetX := Round(dx * A_Index / steps)
            targetY := Round(dy * A_Index / steps)
            moveX := targetX - sentX
            moveY := targetY - sentY
            sentX := targetX
            sentY := targetY

            if (moveX != 0 || moveY != 0)
                DllCall("mouse_event", "UInt", 0x0001, "Int", moveX, "Int", moveY, "UInt", 0, "UPtr", 0)
            Sleep(stepDelay)
        }

        Sleep(20)
        SendEvent("{RButton Up}")
        Sleep(80)
        return true
    } catch as e {
        try SendEvent("{RButton Up}")
        SetStatus("Camera Rotate error: " e.Message)
        return false
    }
}


DoClick(node, button) {
    if !ResolveClickPoint(node, &px, &py, &locText) {
        SetStatus(TypeName(node.type) " #" node.id " has no click location. Right-click it and choose Change Location.")
        return false
    }

    ; Left Click / Right Click nodes use the old reliable coordinate click as
    ; the primary send method. The per-line break update can cause the same
    ; click node to be reached through loop/fail routes, and split Natro-style
    ; button-down/button-up clicks can be swallowed in that linked route state.
    ; Coordinates are unchanged; only the actual send method is restored here.
    SetStatus(button " click #" node.id " at " locText " using direct coordinate click.")
    try {
        try ActivateRoblox()
        catch {
        }
        sx := Round(px)
        sy := Round(py)
        try SendEvent("{Click " sx " " sy " 0}")
        try DllCall("SetCursorPos", "Int", sx, "Int", sy)
        Sleep(80)
        if (button = "Right")
            Click(sx, sy, "Right")
        else
            Click(sx, sy)
        Sleep(180)
        return true
    } catch as e {
        SetStatus("Click error: " e.Message)
        return false
    }
}

DoScroll(node, direction) {
    if !ResolveClickPoint(node, &px, &py, &locText) {
        SetStatus(TypeName(node.type) " #" node.id " has no scroll location. Right-click it and choose Change Location.")
        return false
    }

    amt := Round(Number(node.scrollAmount))
    if (amt < 1)
        amt := 1
    if (amt > 100)
        amt := 100

    delayMs := Round(Number(node.scrollDelayMs))
    if (delayMs < 0)
        delayMs := 0
    if (delayMs > 10000)
        delayMs := 10000

    wheelKey := (direction = "Down") ? "WheelDown" : "WheelUp"
    SetStatus("Scroll " direction " #" node.id " at " locText " amount " amt ", delay " delayMs "ms, Natro inventory wheel.")

    try {
        hwnd := GetRobloxHwnd()
        if (hwnd) {
            ; Match Natro Macro's inventory scroll style: activate Roblox first,
            ; move the cursor with Click count 0, then send a counted Wheel input.
            ; This works better in RDP than mouse_event / WM_MOUSEWHEEL for Roblox.
            ActivateRoblox()
        }

        remaining := amt
        while (remaining > 0) {
            batch := remaining >= 3 ? 3 : remaining

            ; Natro uses SendEvent Click x y 0 before wheel. Count 0 moves the
            ; cursor to the scrollable inventory/menu area without actually clicking.
            try SendEvent("{Click " px " " py " 0}")
            try DllCall("SetCursorPos", "Int", px, "Int", py)
            Sleep(25)

            ; Main Natro-style scroll command.
            SendInput("{" wheelKey " " batch "}")

            remaining -= batch
            if (remaining > 0)
                Sleep(delayMs > 0 ? delayMs : 50)
        }

        ; Give Roblox UI a moment to finish its scroll animation, like Natro does.
        Sleep(Max(delayMs, 120))
        return true
    } catch as e {
        SetStatus("Scroll error: " e.Message)
        return false
    }
}

SendOneRobloxWheelTick(px, py, wheelKey, wheelDelta, hwnd := 0) {
    DllCall("SetCursorPos", "Int", px, "Int", py)

    ; 1) Real mouse-wheel style event.
    try DllCall("mouse_event", "UInt", 0x0800, "UInt", 0, "UInt", 0, "Int", wheelDelta, "UPtr", 0)
    Sleep(18)

    ; 2) AHK input methods. Some Roblox installs accept one but not the other.
    try SendInput("{" wheelKey "}")
    Sleep(18)
    try SendEvent("{" wheelKey "}")
    Sleep(18)

    ; 3) Direct WM_MOUSEWHEEL message fallback to the Roblox window.
    if (hwnd) {
        try {
            deltaWord := wheelDelta & 0xFFFF
            wParam := deltaWord << 16
            lParam := ((py & 0xFFFF) << 16) | (px & 0xFFFF)
            DllCall("PostMessage", "Ptr", hwnd, "UInt", 0x020A, "UPtr", wParam, "UPtr", lParam, "Int")
        }
    }
}

SendOneRobloxRdpScrollKey(direction) {
    ; Fallback for Roblox inside RDP: wheel events can be ignored when the remote
    ; session/window is not treating the cursor as a real active mouse. Keyboard
    ; scrolling often still reaches the focused Roblox menu/list after the scroll
    ; point was clicked by DoScroll().
    arrowKey := (direction = "Down") ? "Down" : "Up"
    pageKey := (direction = "Down") ? "PgDn" : "PgUp"

    try SendInput("{" arrowKey "}")
    Sleep(8)
    try SendEvent("{" arrowKey "}")

    ; Page keys are stronger, but can jump too far if sent every tick. Use them
    ; lightly through the helper's static counter so long scrolls still move.
    static rdpScrollKeyCounter := 0
    rdpScrollKeyCounter += 1
    if (Mod(rdpScrollKeyCounter, 4) = 0) {
        Sleep(8)
        try SendInput("{" pageKey "}")
    }
}

ScreenToRobloxRelExact(sx, sy, &rx, &ry, &cxOut := 0, &cyOut := 0, &cwOut := 0, &chOut := 0) {
    if !GetRobloxClientRect(&cx, &cy, &cw, &ch)
        return false
    rx := Round(sx - cx)
    ry := Round(sy - cy)
    cxOut := cx
    cyOut := cy
    cwOut := cw
    chOut := ch
    return (rx >= 0 && ry >= 0 && rx < cw && ry < ch)
}

ResolveColorPoint(node, &sx, &sy, &locText) {
    ; Always prefer Roblox-client-relative scaling when available.
    ; Old saves stored raw client pixels, so this converts them through the saved/inferred client size.
    if (node.colorUseRel && node.colorRelX != "" && node.colorRelY != "") {
        bw := FirstPositiveNumber(node.colorPickClientW, node.ocrPickClientW, node.specialRegionPickClientW)
        bh := FirstPositiveNumber(node.colorPickClientH, node.ocrPickClientH, node.specialRegionPickClientH)
        if (bw <= 0)
            bw := InferSavedClientW(node)
        if (bh <= 0)
            bh := InferSavedClientH(node)
        if ResolveScaledClientPoint(node.colorRelX, node.colorRelY, bw, bh, "Color point", &sx, &sy, &locText)
            return true
    }
    if (node.colorX != "" && node.colorY != "") {
        sx := Round(Number(node.colorX))
        sy := Round(Number(node.colorY))
        ; Auto-learn relative scaling when an old absolute point is currently inside Roblox.
        if (!node.colorUseRel && ScreenToRobloxRelExact(sx, sy, &rx, &ry, &cx, &cy, &cw, &ch)) {
            node.colorRelX := rx
            node.colorRelY := ry
            node.colorUseRel := 1
            node.colorPickClientX := cx
            node.colorPickClientY := cy
            node.colorPickClientW := cw
            node.colorPickClientH := ch
            locText := "screen " sx "," sy " / learned R " rx "," ry " on " cw "x" ch
            return true
        }
        locText := "absolute screen " sx "," sy
        return true
    }
    return false
}

ResolveClickPoint(node, &sx, &sy, &locText) {
    ; Always prefer Roblox-client-relative scaling when available.
    ; This keeps clicks/scroll points working when another user runs the same INI at 1440p/fullscreen.
    if (node.clickUseRel && node.clickRelX != "" && node.clickRelY != "") {
        bw := FirstPositiveNumber(node.clickPickClientW, node.ocrPickClientW, node.specialRegionPickClientW)
        bh := FirstPositiveNumber(node.clickPickClientH, node.ocrPickClientH, node.specialRegionPickClientH)
        if (bw <= 0)
            bw := InferSavedClientW(node)
        if (bh <= 0)
            bh := InferSavedClientH(node)
        if ResolveScaledClientPoint(node.clickRelX, node.clickRelY, bw, bh, "Click point", &sx, &sy, &locText)
            return true
    }
    if (node.clickX != "" && node.clickY != "") {
        sx := Round(Number(node.clickX))
        sy := Round(Number(node.clickY))
        ; Auto-learn relative scaling when an old absolute point is currently inside Roblox.
        if (!node.clickUseRel && ScreenToRobloxRelExact(sx, sy, &rx, &ry, &cx, &cy, &cw, &ch)) {
            node.clickRelX := rx
            node.clickRelY := ry
            node.clickUseRel := 1
            node.clickPickClientX := cx
            node.clickPickClientY := cy
            node.clickPickClientW := cw
            node.clickPickClientH := ch
            locText := "screen " sx "," sy " / learned R " rx "," ry " on " cw "x" ch
            return true
        }
        locText := "absolute screen " sx "," sy
        return true
    }
    return false
}

; -----------------------------
; Special Function: color search + Roblox movement
; -----------------------------
SpecialStatus(msg) {
    ; Use the same headless/outside-Roblox status overlay as normal flow status.
    SetStatus(msg)
}

TestSpecialColorNode(id) {
    global Nodes, mainGui
    if !Nodes.Has(id)
        return
    node := Nodes[id]
    SpecialStatus("Testing Special Function color. Whiteboard hides briefly...")
    try mainGui.Hide()
    Sleep(120)
    if SpecialFindTargetColor(node, &fx, &fy, false) {
        ShowSpecialMarker(fx, fy)
        MsgBox("Special Function #" id " detected color at:`nX=" fx " Y=" fy)
    } else {
        MsgBox("Special Function #" id " did not detect " node.colorHex ". Try picking the brighter/exact pixel or increasing tolerance.")
    }
    HideSpecialMarker()
    ToolTip()
    try mainGui.Show()
    SetStatus("Special color test finished.")
}

RunSpecialFunctionNode(id, fromFlow := true) {
    global Nodes, mainGui, Running
    if !Nodes.Has(id)
        return false
    node := Nodes[id]

    if (fromFlow && SpecialDuplicateStartSuppressed(node)) {
        remaining := Max(0, Round((Number(node.specialSuppressUntil) - A_TickCount) / 1000, 1))
        SetStatus("Auto Wagon Walker #" id " stale/duplicate start ignored for " remaining "s.")
        return false
    }
    if (node.specialRunning) {
        SetStatus("Auto Wagon Walker #" id " is already running; duplicate start ignored.")
        return false
    }
    node.specialRunning := true

    if !GetRobloxHwnd() {
        if (!fromFlow)
            MsgBox("Roblox window was not found. Open Roblox first, then run Special Function #" id ".")
        node.specialRunning := false
        return false
    }

    wasRunning := Running
    if (!fromFlow)
        Running := true

    SpecialStatus("Special Function #" id " starting. Whiteboard hidden. Press F1 or Esc to stop/show the GUI. Use the window X to close.")
    try mainGui.Hide()

    ok := false
    try {
        ok := SpecialMovementFlow(node)
    } catch as e {
        MsgBox("Special Function error:`n`n" e.Message "`n`nLine: " e.Line)
        ok := false
    } finally {
        ReleaseSpecialKeys()
        HideSpecialMarker()
        node.specialRunning := false
        if (fromFlow)
            try node.specialSuppressUntil := A_TickCount + 5000
        if (!fromFlow) {
            ToolTip()
            try mainGui.Show()
            Running := false
        } else {
            Running := wasRunning
            ; Keep the whiteboard hidden while the repeating flow is still running.
            if Running
                SetStatus("Special Function finished. Duplicate Auto Wagon starts ignored for 5s. Press Esc to stop/show the GUI.")
            else {
                ToolTip()
                try mainGui.Show()
            }
        }
    }
    return ok
}


AutoWagonStage(node, phase) {
    ; Lightweight phase heartbeat for Auto Wagon. This keeps the relay state fresh
    ; across loopbacks, so old pre-jump stages do not block the next loop.
    if ShouldPortSyncNode(node)
        PortSetStage("AutoWagon:" phase)
}

SpecialPortSyncBeforeJump(node) {
    ; Internal Auto Wagon barrier: all connected copies with the same password wait here
    ; after walk/back/zoom/re-center and before double jump + final walk.
    if !ShouldPortSyncNode(node)
        return true

    stage := "AutoWagon:prejump"
    barrier := "AutoWagon:prejump"
    PortSetStage(stage)
    SpecialStatus("Auto Wagon sync: this copy is re-centered. Waiting for other same-password ports before double jump...")

    ; Cloudflare/HTTP relay path uses server-side barrier release latch.
    ; This avoids the race where the last player releases and changes to jumping
    ; before the first player polls again, leaving the first player stuck forever.
    if PortUsesRelay() {
        start := A_TickCount
        loop {
            if SpecialCheckStop(false)
                return false
            resp := FlowRelayBarrier(barrier, stage)
            if (resp != "" && RelayJsonBool(resp, "released"))
                break

            waiting := resp != "" ? RelayJsonWaitingCount(resp) : -1
            elapsed := Round((A_TickCount - start) / 1000, 1)
            if (waiting >= 0)
                SpecialStatus("Auto Wagon sync: waiting at pre-jump. Missing " waiting " port(s). " elapsed "s...")
            else
                SpecialStatus("Auto Wagon sync: waiting at pre-jump. Relay retrying... " elapsed "s...")
            Sleep(250)
        }
        PortSetStage("AutoWagon:jumping")
        SpecialStatus("Auto Wagon sync: relay released everyone. Double jumping together.")
        Sleep(80)
        return true
    }

    ; Local same-PC fallback.
    start := A_TickCount
    loop {
        if SpecialCheckStop(false)
            return false

        PortWritePeer(stage)
        peers := ActivePortPeers()
        if (peers.Length <= 1)
            break

        allReady := true
        waiting := 0
        stageSummary := ""
        for _, peer in peers {
            pst := String(peer.stage)
            if (pst != stage && pst != "AutoWagon:jumping") {
                allReady := false
                waiting += 1
            }
            shownName := peer.name != "" ? peer.name : "Crewmate"
            stageSummary .= (stageSummary = "" ? "" : " | ") shownName ":" Shorten(pst, 34)
        }
        if allReady
            break

        elapsed := Round((A_TickCount - start) / 1000, 1)
        SpecialStatus("Auto Wagon sync: waiting for " waiting " local port(s) at pre-jump. " elapsed "s. " stageSummary)
        Sleep(250)
    }

    PortSetStage("AutoWagon:jumping")
    SpecialStatus("Auto Wagon sync: all connected ports reached pre-jump. Double jumping together.")
    Sleep(80)
    return true
}

SpecialMovementFlow(node) {
    global Running
    if !Running
        return false

    ActivateRoblox()
    SpecialCheckStop()

    AutoWagonStage(node, "start")
    SpecialStatus("Special: full zoom out at start...")
    SpecialFullZoomOut(30, 15)
    Sleep(100)
    SpecialCheckStop()

    AutoWagonStage(node, "searching")
    SpecialStatus("Special: searching/rotating until color is found...")
    if !SpecialSearchUntilFound(node, &fx, &fy)
        return false
    SpecialCheckStop()

    AutoWagonStage(node, "center_first")
    SpecialStatus("Special: centering color on Roblox X middle...")
    SpecialCenterColorWithCamera(node)
    SpecialCheckStop()

    AutoWagonStage(node, "walk_forward")
    SpecialStatus("Special: walking forward W for 3 seconds...")
    SpecialHoldKey("w", 3000)
    Sleep(120)
    SpecialCheckStop()

    AutoWagonStage(node, "walk_back")
    SpecialStatus("Special: walking back S for 50ms...")
    SpecialHoldKey("s", 50)
    Sleep(80)
    SpecialCheckStop()

    AutoWagonStage(node, "zoom_before_recenter")
    SpecialStatus("Special: full zoom out before re-center...")
    SpecialFullZoomOut(30, 15)
    Sleep(100)
    SpecialCheckStop()

    SpecialStatus("Special: waiting 0.5s before re-check...")
    Sleep(500)
    SpecialCheckStop()

    AutoWagonStage(node, "re_searching")
    SpecialStatus("Special: re-searching color after walk...")
    if !SpecialSearchUntilFound(node, &fx2, &fy2)
        return false
    SpecialCheckStop()

    AutoWagonStage(node, "recenter_before_jump")
    SpecialStatus("Special: re-centering color before double jump...")
    SpecialCenterColorWithCamera(node)
    SpecialCheckStop()

    if !SpecialPortSyncBeforeJump(node)
        return false
    SpecialCheckStop()

    AutoWagonStage(node, "jumping")
    SpecialStatus("Special: double jump...")
    SpecialTapKey("Space", 60)
    Sleep(250)
    SpecialTapKey("Space", 60)
    Sleep(50)
    SpecialCheckStop()

    AutoWagonStage(node, "postjump_walk")
    SpecialStatus("Special: walking forward W for 350ms, then stop...")
    SpecialHoldKey("w", 350)
    Sleep(120)
    ReleaseSpecialKeys()
    AutoWagonStage(node, "complete")
    SpecialStatus("Special Function complete.")
    return true
}

SpecialSearchUntilFound(node, &outX, &outY) {
    missCount := 0
    checksBeforeRotate := 5
    searchStartTick := A_TickCount
    rotating := false
    lastStatusTick := 0

    Loop {
        if SpecialCheckStop(false) {
            if rotating {
                try SendEvent("{Left up}")
            }
            return false
        }

        if SpecialAutoWagonBreakTriggered(node, searchStartTick, &breakDesc) {
            if rotating {
                try SendEvent("{Left up}")
            }
            ReleaseSpecialKeys()
            HideSpecialMarker()
            ToolTip()
            SpecialStatus("Auto Wagon break line triggered while searching: " breakDesc ".")
            return false
        }

        if SpecialFindTargetColor(node, &outX, &outY, true) {
            if rotating {
                try SendEvent("{Left up}")
                Sleep(60)
            }
            ShowSpecialMarker(outX, outY)
            SpecialStatus("Special: color found at " outX "," outY ".")
            return true
        }

        elapsed := Round((A_TickCount - searchStartTick) / 1000, 1)

        if !rotating {
            missCount += 1
            SpecialStatus("Special: color not visible. Miss " missCount "/" checksBeforeRotate ". Search " elapsed "s.")
            if (missCount >= checksBeforeRotate) {
                SpecialStatus("Special: 5 misses - full zoom out, then hold Left while checking color...")
                HideSpecialMarker()
                ToolTip()
                SpecialFullZoomOut(30, 15)
                SpecialCheckStop(false)

                if SpecialAutoWagonBreakTriggered(node, searchStartTick, &breakDesc) {
                    ReleaseSpecialKeys()
                    HideSpecialMarker()
                    ToolTip()
                    SpecialStatus("Auto Wagon break line triggered before rotate: " breakDesc ".")
                    return false
                }

                ActivateRoblox()
                Sleep(60)
                SendEvent("{Left down}")
                rotating := true
                lastStatusTick := A_TickCount
                SpecialStatus("Special: holding Left and checking color continuously...")
            } else {
                Sleep(90)
            }
        } else {
            ; Keep Left held down while scanning. This avoids the old tap-release-tap camera rotation.
            if (A_TickCount - lastStatusTick > 650) {
                SpecialStatus("Special: holding Left, still searching color... " elapsed "s.")
                lastStatusTick := A_TickCount
            }
            Sleep(45)
        }
    }
}

SpecialAutoWagonBreakSeconds(link, node) {
    ; Auto Wagon Walker cannot use failed-check count reliably while the camera is
    ; rotating/searching. Treat every red fail line from SPECIAL as seconds-only.
    ; If an older save has triggerMode=node/count, use the number that exists as
    ; seconds so old lines still work instead of never firing.
    try mode := NormalizeFailLineMode(link.triggerMode)
    catch {
        mode := "node"
    }

    val := 0
    if (mode = "seconds") {
        try val := Number(link.triggerSeconds)
        catch {
            val := 0
        }
    } else if (mode = "count") {
        try val := Number(link.triggerCount)
        catch {
            val := 0
        }
    } else {
        try val := Number(link.triggerSeconds)
        catch {
            val := 0
        }
        if (val <= 0)
            val := FailCheckSeconds(node)
    }

    if (val <= 0)
        val := FailCheckSeconds(node)
    return Max(1, Min(3600, val))
}

SpecialAutoWagonBreakReady(link, node, elapsed) {
    return elapsed >= SpecialAutoWagonBreakSeconds(link, node)
}

SpecialAutoWagonBreakHitText(link, node) {
    return "#" link.toId " at " SpecialAutoWagonBreakSeconds(link, node) "s"
}

SpecialAutoWagonBreakTriggered(node, searchStartTick, &desc) {
    ; Do not use normal FailLineTriggered() here because normal OCR/color checks
    ; support count mode. Auto Wagon search has no meaningful count, so all red
    ; fail/break lines from the wagon walker are treated as seconds-only.
    try wagonStartTick := node.wagonBreakStartedTick
    catch {
        wagonStartTick := 0
    }
    if (!wagonStartTick) {
        wagonStartTick := searchStartTick
        try node.wagonBreakStartedTick := wagonStartTick
    }
    elapsed := (A_TickCount - wagonStartTick) / 1000
    links := FailLinksFrom(node.id)
    if (links.Length = 0) {
        desc := ""
        return false
    }

    hitLinks := []
    for _, link in links {
        if SpecialAutoWagonBreakReady(link, node, elapsed)
            hitLinks.Push(link)
    }

    if (hitLinks.Length = 0) {
        desc := ""
        return false
    }

    ; Same priority rule as normal red lines: the hard reset only suppresses its
    ; sibling once the hard reset seconds timer is ready. Until then, the shorter
    ; wagon break route can still run.
    finalLinks := []
    suppressed := []
    for _, hit in hitLinks {
        blocked := false
        for _, priority in links {
            if SameFailLink(priority, hit)
                continue
            if (LinkStopsSibling(priority, hit.toId) && SpecialAutoWagonBreakReady(priority, node, elapsed)) {
                blocked := true
                suppressed.Push("#" hit.toId " stopped by priority #" priority.toId)
                break
            }
        }
        if !blocked
            finalLinks.Push(hit)
    }

    if (finalLinks.Length = 0) {
        desc := ""
        if (suppressed.Length > 0) {
            waitText := ""
            for idx, part in suppressed {
                if (idx > 1)
                    waitText .= ", "
                waitText .= part
            }
            SetStatus("Auto Wagon lower break route suppressed: " waitText ".")
        }
        return false
    }

    targets := []
    parts := []
    for _, link in finalLinks {
        targets.Push(link.toId)
        parts.Push(SpecialAutoWagonBreakHitText(link, node))
    }
    try node.triggeredFailTargets := targets
    for _, link in finalLinks {
        try stopList := Trim(link.stopSiblingFailTargets)
        catch {
            stopList := ""
        }
        if (stopList != "") {
            try node.wagonBreakStartedTick := 0
            break
        }
    }

    desc := ""
    for idx, part in parts {
        if (idx > 1)
            desc .= ", "
        desc .= part
    }
    if (suppressed.Length > 0) {
        desc .= " | stopped "
        for idx, part in suppressed {
            if (idx > 1)
                desc .= ", "
            desc .= part
        }
    }
    return true
}

SpecialCenterColorWithCamera(node) {
    centerTolX := 15
    maxAttempts := 40
    centerPulseMs := 35
    Loop maxAttempts {
        if SpecialCheckStop(false)
            return false

        if !SpecialFindTargetColor(node, &fx, &fy, true) {
            SpecialStatus("Special: lost color during centering; searching again...")
            if !SpecialSearchUntilFound(node, &fx, &fy)
                return false
        }

        ShowSpecialMarker(fx, fy)
        if !GetRobloxClientRect(&cx, &cy, &cw, &ch) {
            cx := 0, cy := 0, cw := A_ScreenWidth, ch := A_ScreenHeight
        }
        targetX := cx + cw / 2
        errX := fx - targetX
        if (Abs(errX) <= centerTolX) {
            SpecialStatus("Special: centered. errX=" Round(errX))
            return true
        }

        key := (errX > 0) ? "Right" : "Left"
        SpecialStatus("Special: centering errX=" Round(errX) ", tap " key " " centerPulseMs "ms.")
        SpecialTapKey(key, centerPulseMs)
        Sleep(90)
    }
    SpecialStatus("Special: centering timed out, continuing anyway.")
    return false
}

SpecialFindTargetColor(node, &fx, &fy, fastOnly := true) {
    HideSpecialMarker()
    BeginScreenRead()
    try {
        if !GetRobloxClientRect(&x, &y, &w, &h) {
            x := 0, y := 0, w := A_ScreenWidth, h := A_ScreenHeight
        }
        x1 := Round(x), y1 := Round(y), x2 := Round(x + w - 1), y2 := Round(y + h - 1)

        hex := NormalizeHex(node.colorHex, false)
        if (hex = "")
            return false
        tol := Round(Number(node.tolerance))
        colorRGB := Integer("0x" hex)
        colorBGR := RGBtoBGR(colorRGB)

        try {
            if PixelSearch(&fx, &fy, x1, y1, x2, y2, colorRGB, tol)
                return true
        } catch {
        }

        try {
            if PixelSearch(&fx, &fy, x1, y1, x2, y2, colorBGR, tol)
                return true
        } catch {
        }

        if fastOnly
            return false

        step := 4
        yy := y1
        while (yy <= y2) {
            xx := x1
            while (xx <= x2) {
                try c := PixelGetColor(xx, yy, "RGB")
                catch {
                    xx += step
                    continue
                }
                if SpecialColorNear(c, colorRGB, tol) {
                    fx := xx, fy := yy
                    return true
                }
                xx += step
            }
            yy += step
        }
        return false
    } finally {
        EndScreenRead()
    }
}


SpecialColorNear(c1, c2, tol) {
    r1 := (c1 >> 16) & 255, g1 := (c1 >> 8) & 255, b1 := c1 & 255
    r2 := (c2 >> 16) & 255, g2 := (c2 >> 8) & 255, b2 := c2 & 255
    return (Abs(r1-r2) <= tol && Abs(g1-g2) <= tol && Abs(b1-b2) <= tol)
}

SpecialTapKey(key, ms := 60) {
    SpecialCheckStop(false)
    SendEvent("{" key " down}")
    Sleep(ms)
    SendEvent("{" key " up}")
}

SpecialHoldKey(key, ms) {
    SpecialCheckStop(false)
    SendEvent("{" key " down}")
    Sleep(ms)
    SendEvent("{" key " up}")
}

SpecialFullZoomOut(ticks := 30, delayMs := 15) {
    ActivateRoblox()
    Loop ticks {
        if SpecialCheckStop(false)
            return false
        SendEvent("{WheelDown}")
        Sleep(delayMs)
    }
    return true
}

ReleaseSpecialKeys() {
    for key in ["w", "a", "s", "d", "Left", "Right", "Up", "Down", "Space", "RButton"] {
        try SendEvent("{" key " up}")
    }
}

SpecialCheckStop(throwOnStop := true) {
    global Running
    if !Running {
        ReleaseSpecialKeys()
        if throwOnStop
            throw Error("Stopped by user.")
        return true
    }
    return false
}

ShowSpecialMarker(x, y) {
    global specialMarkerGui
    HideSpecialMarker()
    specialMarkerGui := Gui("+AlwaysOnTop -Caption +ToolWindow -DPIScale")
    specialMarkerGui.BackColor := "111111"
    specialMarkerGui.SetFont("s8 c00FF00 Bold", "Segoe UI")
    specialMarkerGui.AddText("x0 y0 w78 h22 +Center +Border", "DETECTED")
    specialMarkerGui.Show("x" (x - 39) " y" (y + 14) " w78 h22 NoActivate")
    WinSetTransparent(230, "ahk_id " specialMarkerGui.Hwnd)
}

HideSpecialMarker() {
    global specialMarkerGui
    try specialMarkerGui.Destroy()
    specialMarkerGui := ""
}

; -----------------------------
; Roblox client helpers
; -----------------------------
GetRobloxHwnd() {
    hwnd := WinExist("ahk_exe RobloxPlayerBeta.exe")
    if (!hwnd)
        hwnd := WinExist("Roblox")
    return hwnd ? hwnd : 0
}

ActivateRoblox() {
    hwnd := GetRobloxHwnd()
    if (!hwnd)
        throw Error("Roblox window not found.")
    WinActivate("ahk_id " hwnd)
    Sleep(250)
}

GetRobloxClientRect(&x, &y, &w, &h) {
    hwnd := GetRobloxHwnd()
    if (!hwnd)
        return false

    rect := Buffer(16, 0)
    pt := Buffer(8, 0)
    try {
        if !DllCall("GetClientRect", "Ptr", hwnd, "Ptr", rect, "Int")
            throw Error("GetClientRect failed")
        if !DllCall("ClientToScreen", "Ptr", hwnd, "Ptr", pt, "Int")
            throw Error("ClientToScreen failed")
        x := NumGet(pt, 0, "Int")
        y := NumGet(pt, 4, "Int")
        w := NumGet(rect, 8, "Int") - NumGet(rect, 0, "Int")
        h := NumGet(rect, 12, "Int") - NumGet(rect, 4, "Int")
        return (w > 0 && h > 0)
    } catch {
        try {
            WinGetClientPos(&x, &y, &w, &h, "ahk_id " hwnd)
            return (w > 0 && h > 0)
        } catch {
            try {
                WinGetPos(&x, &y, &w, &h, "ahk_id " hwnd)
                return (w > 0 && h > 0)
            } catch {
                return false
            }
        }
    }
}

RGBtoBGR(rgb) {
    r := (rgb >> 16) & 255
    g := (rgb >> 8) & 255
    b := rgb & 255
    return (b << 16) | (g << 8) | r
}
