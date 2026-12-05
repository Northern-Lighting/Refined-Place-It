local TOOL_ID = "$refined_place_it_00_editTool"

local editorDialog
local editorListBox
local editorItems = Array()
local editorTarget
local editorSnapshot
local editorHistory = {}
local editorClosing = false
local selectedItemId
local currentTarget
local StartCapture
local EndCapture

local rebuildEditorList
local openChangeFrameDialog
local openAdjustPanel
local openColorPickerForItem
local hideEditorForAdjust

local function clampLayer(layer)
    return math.max(
        FramesPlaceAndStorage.MIN_LAYER,
        math.min(
            FramesPlaceAndStorage.MAX_LAYER,
            math.floor(tonumber(layer) or 1)
        )
    )
end

local function withCapture(x, y, action)
    if StartCapture ~= nil then
        StartCapture(x, y, x, y, x, y)
    end

    local ok, result = pcall(action)

    if EndCapture ~= nil then
        EndCapture()
    end

    if not ok then
        error(result)
    end

    return result
end

local function snapshotCurrentTarget()
    if editorTarget == nil then
        return {}
    end

    return FramesPlaceAndStorage.snapshotTarget(
        editorTarget.anchorX,
        editorTarget.anchorY,
        editorTarget.level
    )
end

local function snapshotItemsEqual(initial, current)
    if #initial ~= #current then
        return false
    end

    local initialById = {}
    for _, item in ipairs(initial) do
        initialById[item.id] = item
    end

    local fields = {
        "draftId",
        "frameIndex",
        "x",
        "y",
        "level",
        "targetKind",
        "anchorX",
        "anchorY",
        "attachmentId",
        "offsetX",
        "offsetY",
        "scaleX",
        "scaleY",
        "alpha",
        "zOrder",
        "emissive",
        "tintR",
        "tintG",
        "tintB",
    }

    for _, currentItem in ipairs(current) do
        local initialItem = initialById[currentItem.id]
        if initialItem == nil then
            return false
        end

        for _, field in ipairs(fields) do
            if initialItem[field] ~= currentItem[field] then
                return false
            end
        end
    end

    return true
end

local function hasEditorChanges()
    if editorTarget == nil or editorSnapshot == nil then
        return false
    end

    return not snapshotItemsEqual(
        editorSnapshot,
        snapshotCurrentTarget()
    )
end

local function pushEditorHistory()
    editorHistory[#editorHistory + 1] = snapshotCurrentTarget()
end

local function restoreSnapshot(snapshot)
    if editorTarget == nil then
        return
    end

    withCapture(editorTarget.anchorX, editorTarget.anchorY, function ()
        FramesPlaceAndStorage.restoreTarget(
            editorTarget.anchorX,
            editorTarget.anchorY,
            editorTarget.level,
            snapshot
        )
    end)
end

local function clearEditorItems()
    for i = #editorItems, 1, -1 do
        editorItems[i]:delete()
    end

    editorItems:clear()
end

local function closeEditor(restore, alreadyClosing)
    if editorClosing then
        return
    end

    if editorDialog == nil and
       editorTarget == nil and
       editorSnapshot == nil then
        return
    end

    editorClosing = true

    if restore and editorSnapshot ~= nil then
        restoreSnapshot(editorSnapshot)
    end

    CtrlPanel.destroyCtrlAction()
    clearEditorItems()

    local dialog = editorDialog
    if dialog ~= nil and not alreadyClosing then
        dialog:close()
    end

    editorDialog = nil
    editorListBox = nil
    editorTarget = nil
    editorSnapshot = nil
    editorHistory = {}
    selectedItemId = nil
    editorClosing = false

    InfoPanel.setCurrentDraft("-")
    InfoPanel.setCurrentLayer(1)
    InfoPanel.setCurrentTileTextureCount(0)
end

hideEditorForAdjust = function ()
    if editorDialog == nil or editorClosing then
        return
    end

    editorClosing = true
    clearEditorItems()

    local dialog = editorDialog
    editorDialog = nil
    editorListBox = nil
    dialog:close()
    editorClosing = false
end

local function undoEditorChange()
    if editorDialog == nil or #editorHistory == 0 then
        return
    end

    local snapshot = table.remove(editorHistory)
    restoreSnapshot(snapshot)
    selectedItemId = nil
    rebuildEditorList()
end

local function selectEditorItem(item)
    if item == nil then
        selectedItemId = nil
        InfoPanel.setCurrentDraft("-")
        InfoPanel.setCurrentLayer(1)
        InfoPanel.setCurrentTileTextureCount(0)
        return
    end

    selectedItemId = item.id
    InfoPanel.setCurrentDraft(item.draftId, item.frameIndex or 1)
    InfoPanel.setCurrentLayer(item.zOrder or 1)
    if editorTarget == nil then
        InfoPanel.setCurrentTileTextureCount(0)
    else
        InfoPanel.setCurrentTileTextureCount(
            FramesPlaceAndStorage.countTargetItems(
                editorTarget.anchorX,
                editorTarget.anchorY,
                editorTarget.level
            )
        )
    end
end

local function getSelectedItem()
    return FramesPlaceAndStorage.getItem(selectedItemId)
end

local function toggleSelectedEmissive()
    local item = getSelectedItem()

    if item == nil then
        Debug.toast(TheoTown.translate("rpi_toast_nothing_placed"))
        return
    end

    pushEditorHistory()
    local updated = withCapture(item.x, item.y, function ()
        return FramesPlaceAndStorage.toggleEmissive(item.id)
    end)

    if updated ~= nil then
        Debug.toast(TheoTown.translate(
            updated.emissive
                and "rpi_general_emissiveOn"
                or "rpi_general_emissiveOff"
        ))
    end
end

openChangeFrameDialog = function (item)
    if item == nil then
        return
    end

    local selectedDraftId = item.draftId
    local selectedFrameIndex = item.frameIndex or 1
    local loadedDraftId = item.draftId
    local frameItems = Array()
    local changeDialog
    local changeListBox

    local function clearFrames()
        for i = #frameItems, 1, -1 do
            frameItems[i]:delete()
        end
        frameItems:clear()
    end

    local function rebuildFrames()
        clearFrames()

        local draft = Draft.getDraft(selectedDraftId)
        if draft == nil then
            return
        end

        local frameCount = 0
        local usePreviewFrames = false
        local okCount, count = pcall(function ()
            return draft:getFrameCount()
        end)

        if okCount and count ~= nil and count > 0 then
            frameCount = count
        else
            local okPreviewCount, previewCount = pcall(function ()
                return draft:getPreviewFrameCount()
            end)
            frameCount = okPreviewCount and previewCount or 0
            usePreviewFrames = true
        end

        for frameIndex = 1, frameCount do
            local okFrame, frame
            if usePreviewFrames then
                okFrame, frame = pcall(function ()
                    return draft:getPreviewFrame(frameIndex)
                end)
            else
                okFrame, frame = pcall(function ()
                    return draft:getFrame(frameIndex)
                end)
            end

            if okFrame and frame ~= nil and frame > 0 then
                local candidate = changeListBox:addCanvas{
                    h = 30,
                    listboxSelectable = true,
                    onClick = function ()
                        selectedFrameIndex = frameIndex
                    end
                }
                frameItems:add(candidate)

                local icon = candidate:addIcon{
                    w = 30,
                    x = 5,
                    icon = frame,
                }
                icon:setAlignment(0, 0.5)

                local label = candidate:addLabel{
                    x = 35,
                    w = -40,
                    text = TheoTown.translate("rpi_frame_label") ..
                        " " .. frameIndex,
                }
                label:setAlignment(0, 0.5)
            end
        end
    end

    changeDialog = GUI.createDialog{
        icon = Icon.EDIT,
        title = TheoTown.translate("rpi_general_changeTexture"),
        text = TheoTown.translate("rpi_general_draftPicker_text"),
        h = 280,
        closeable = true,
        pause = true,
        actions = {
            {
                icon = Icon.CANCEL,
                text = Translation.control_cancel,
                onClick = function ()
                    changeDialog:close()
                end,
                autoClose = false,
            },
            {
                icon = Icon.OK,
                text = Translation.control_ok,
                golden = true,
                onClick = function ()
                    local target = FramesPlaceAndStorage.getItem(item.id)
                    if target == nil then
                        changeDialog:close()
                        return
                    end

                    pushEditorHistory()
                    withCapture(target.x, target.y, function ()
                        FramesPlaceAndStorage.update(target.id, {
                            draftId = selectedDraftId,
                            frameIndex = selectedFrameIndex,
                        })
                    end)
                    changeDialog:close()
                    rebuildEditorList()
                end,
                autoClose = false,
            },
        },
    }

    local field = changeDialog.content:addTextField{
        x = 10,
        y = 20,
        h = 30,
        w = -10,
        text = selectedDraftId,
        onUpdate = function (textField)
            local draftId = textField:getText()
            if draftId == loadedDraftId then
                return
            end

            loadedDraftId = draftId
            selectedDraftId = draftId
            selectedFrameIndex = 1
            rebuildFrames()
        end,
    }
    field:setText(selectedDraftId or "")

    changeListBox = changeDialog.content:addListBox{
        x = 10,
        y = 52,
        w = -10,
        h = -10,
        listboxSelectable = true,
    }
    rebuildFrames()
end

openAdjustPanel = function (item)
    if item == nil then
        return
    end

    selectEditorItem(item)
    hideEditorForAdjust()
    CtrlPanel.destroyCtrlAction()
    CtrlPanel.createCtrlAction{
        onMove = function (dx, dy)
            local target = getSelectedItem()
            if target == nil then
                return
            end

            pushEditorHistory()
            withCapture(target.x, target.y, function ()
                FramesPlaceAndStorage.move(target.id, dx, dy)
            end)
        end,
        onLayerChange = function (delta)
            local target = getSelectedItem()
            if target == nil then
                return
            end

            pushEditorHistory()
            local updated = withCapture(target.x, target.y, function ()
                return FramesPlaceAndStorage.shiftLayer(
                    target.id,
                    delta
                )
            end)

            if updated ~= nil then
                InfoPanel.setCurrentLayer(updated.zOrder)
            end
            rebuildEditorList()
        end,
    }
end

openColorPickerForItem = function (item)
    if item == nil then
        return
    end

    selectEditorItem(item)
    GUI.showColorPicker{
        r = item.tintR or 255,
        g = item.tintG or 255,
        b = item.tintB or 255,
        title = TheoTown.translate("rpi_general_adjustColor"),
        onColor = function (r, g, b)
            local target = FramesPlaceAndStorage.getItem(item.id)
            if target == nil then
                return
            end

            pushEditorHistory()
            withCapture(target.x, target.y, function ()
                FramesPlaceAndStorage.setColor(target.id, r, g, b)
            end)
        end,
    }
end

local function withSelectedEditorItem(action)
    local item = getSelectedItem()

    if item == nil then
        Debug.toast(TheoTown.translate("rpi_toast_nothing_placed"))
        return
    end

    action(item)
end

local function changeSelectedTexture()
    withSelectedEditorItem(openChangeFrameDialog)
end

local function locateSelectedItem()
    withSelectedEditorItem(openAdjustPanel)
end

local function resetSelectedItem()
    withSelectedEditorItem(function (item)
        pushEditorHistory()
        local updated = withCapture(item.x, item.y, function ()
            return FramesPlaceAndStorage.reset(item.id)
        end)

        if updated ~= nil then
            InfoPanel.setCurrentLayer(updated.zOrder)
        end

        rebuildEditorList()
    end)
end

local function colorSelectedItem()
    withSelectedEditorItem(openColorPickerForItem)
end

rebuildEditorList = function ()
    if editorDialog == nil or editorListBox == nil or editorTarget == nil then
        return
    end

    clearEditorItems()
    local items = FramesPlaceAndStorage.getTargetItems(
        editorTarget.anchorX,
        editorTarget.anchorY,
        editorTarget.level
    )
    local draftIdCounts = {}
    local draftOrdinalById = {}
    for _, item in ipairs(items) do
        local count = (draftIdCounts[item.draftId] or 0) + 1
        draftIdCounts[item.draftId] = count
        draftOrdinalById[item.id] = count
    end

    table.sort(items, function (a, b)
        if (a.zOrder or 1) == (b.zOrder or 1) then
            return (a.id or 0) < (b.id or 0)
        end
        return (a.zOrder or 1) < (b.zOrder or 1)
    end)

    if #items == 0 then
        selectEditorItem(nil)
        return
    end

    local selectedExists = false
    for _, item in ipairs(items) do
        if item.id == selectedItemId then
            selectedExists = true
            break
        end
    end

    if not selectedExists then
        selectedItemId = items[1].id
    end
    selectEditorItem(FramesPlaceAndStorage.getItem(selectedItemId))

    local selectedRowIndex

    for rowIndex, item in ipairs(items) do
        if item.id == selectedItemId then
            selectedRowIndex = rowIndex
        end

        local entry = editorListBox:addCanvas{
            h = 30,
            listboxSelectable = true,
            onClick = function ()
                selectEditorItem(item)
                pcall(
                    editorListBox.selectItemIndex,
                    editorListBox,
                    rowIndex - 1
                )
            end,
        }
        editorItems:add(entry)

        local frame = FramesPlaceAndStorage.getFrame(item)
        local icon = entry:addIcon{
            w = 30,
            x = 5,
            icon = frame or Icon.REGION_SHOW,
        }
        icon:setAlignment(0, 0.5)

        local label = entry:addLabel{
            x = 35,
            w = -40,
            text = item.draftId .. " ("
                .. (draftOrdinalById[item.id] or 1) .. ")",
        }
        label:setAlignment(0, 0.5)

        entry:addButton{
            x = -35,
            width = 30,
            icon = Icon.TRASH,
            onClick = function ()
                selectEditorItem(item)
                pushEditorHistory()
                withCapture(item.x, item.y, function ()
                    FramesPlaceAndStorage.remove(item.id)
                end)
                selectedItemId = nil
                rebuildEditorList()
            end,
        }
    end

    if selectedRowIndex ~= nil then
        pcall(
            editorListBox.selectItemIndex,
            editorListBox,
            selectedRowIndex - 1
        )
    end
end

local function openEditor()
    if currentTarget == nil then
        currentTarget = editorTarget
    end

    if currentTarget == nil then
        Debug.toast(TheoTown.translate("rpi_toast_no_target"))
        return
    end

    if editorDialog ~= nil then
        return
    end

    local items = FramesPlaceAndStorage.getTargetItems(
        currentTarget.anchorX,
        currentTarget.anchorY,
        currentTarget.level
    )
    if #items == 0 then
        Debug.toast(TheoTown.translate("rpi_toast_no_target"))
        return
    end

    local reuseSession = editorTarget ~= nil and
        editorSnapshot ~= nil and
        editorTarget.kind == currentTarget.kind and
        editorTarget.anchorX == currentTarget.anchorX and
        editorTarget.anchorY == currentTarget.anchorY and
        editorTarget.level == currentTarget.level

    if not reuseSession then
        if editorTarget ~= nil then
            closeEditor(true)
        end

        editorTarget = currentTarget
        editorSnapshot = snapshotCurrentTarget()
        editorHistory = {}
        selectedItemId = nil
    else
        editorTarget = currentTarget
    end

    editorDialog = GUI.createDialog{
        icon = Icon.CENTER,
        title = TheoTown.translate("rpi_editTool_remove&change"),
        text = TheoTown.translate("rpi_editToolTitle"),
        h = 280,
        closeable = true,
        pause = true,
        onClose = function ()
            closeEditor(true, true)
        end,
        actions = {
            {
                icon = Icon.CANCEL,
                text = Translation.control_cancel,
                onClick = function ()
                    closeEditor(true)
                end,
                autoClose = false,
            },
            {
                icon = Icon.OK,
                text = Translation.control_ok,
                golden = true,
                onClick = function ()
                    closeEditor(false)
                end,
                autoClose = false,
            },
        },
    }

    editorListBox = editorDialog.content:addListBox{
        x = 10,
        y = 20,
        w = -10,
        h = 120,
        listboxSelectable = true,
    }

    editorDialog.content:addButton{
        x = -71,
        y = 146,
        w = 60,
        h = 30,
        icon = Icon.BACKWARD,
        text = TheoTown.translate("rpi_editTool_undo"),
        onClick = undoEditorChange,
    }

    editorDialog.content:addButton{
        x = 10,
        y = 146,
        w = 30,
        h = 30,
        icon = Icon.COPY,
        onClick = changeSelectedTexture,
    }

    editorDialog.content:addButton{
        x = 41,
        y = 146,
        w = 30,
        h = 30,
        icon = Icon.LOCATE,
        onClick = locateSelectedItem,
    }

    editorDialog.content:addButton{
        x = 72,
        y = 146,
        w = 30,
        h = 30,
        icon = Icon.RESET,
        onClick = resetSelectedItem,
    }

    editorDialog.content:addButton{
        x = 103,
        y = 146,
        w = 30,
        h = 30,
        icon = Icon.WEATHER_LIGHTING,
        isPressed = function ()
            local item = getSelectedItem()
            return item ~= nil and item.emissive == true
        end,
        onClick = toggleSelectedEmissive,
    }

    editorDialog.content:addButton{
        x = 134,
        y = 146,
        w = 30,
        h = 30,
        icon = Icon.COLOR,
        onClick = colorSelectedItem,
    }

    rebuildEditorList()
end

local function displayEditToolAction()
    TheoTown.registerToolAction{
        icon = Icon.SETTINGS,
        name = TheoTown.translate("rpi_mainMenu_title"),
        onClick = function ()
            City.createDraftDrawer("$refined_place_it_00").select()
            GUI.get("cmdCloseTool"):click()
        end,
    }

    TheoTown.registerToolAction{
        icon = Icon.EDIT,
        name = TheoTown.translate("rpi_editTool_remove&change"),
        onClick = function ()
            openEditor()
        end,
    }

    TheoTown.registerToolAction{
        icon = Icon.OK,
        name = TheoTown.translate("rpi_editTool_save"),
        visible = hasEditorChanges,
        onClick = function ()
            closeEditor(false)
        end,
    }

    StartCapture, EndCapture = TheoTown.addUndoButton()
end

function script:lateInit()
    FramesPlaceAndStorage.installWorldLayer()
end

function script:click(x, y)
    if editorDialog == nil and editorTarget ~= nil then
        closeEditor(true)
    end

    local target = FramesPlaceAndStorage.getTargetInfo(
        x,
        y,
        0,
        false
    )

    if target == nil or #FramesPlaceAndStorage.getTargetItems(
        target.anchorX,
        target.anchorY,
        target.level
    ) == 0 then
        Debug.toast(TheoTown.translate("rpi_toast_no_target"))
        return false
    end

    currentTarget = target
    openEditor()
    return false
end

function script:draw(tileX, tileY, hoverX, hoverY)
    DotPreview.track(TOOL_ID, tileX, tileY, hoverX, hoverY)
    if tileX == hoverX and tileY == hoverY then
        InfoPanel.setCurrentTileTextureCount(
            FramesPlaceAndStorage.countTargetItems(tileX, tileY, 0)
        )
    end
    FramesPlaceAndStorage.drawTarget(tileX, tileY, 0)

    if selectedItemId ~= nil then
        FramesPlaceAndStorage.drawHighlight(
            selectedItemId,
            tileX,
            tileY,
            0
        )
    end
end

function script:drawCity()
    DotPreview.drawCity(TOOL_ID)
end

function script:event(x, y, level, event, source)
    if event == Script.EVENT_TOOL_ENTER then
        DotPreview.activate(TOOL_ID)

        local draft = assert(Draft.getDraft(
            "$refined_place_it_00_editTool"
        ))
        Draft.setFrame(draft, 1, Icon.CENTER)

        displayEditToolAction()
        InfoPanel.createInfoPanel()
        InfoPanel.setCurrentDraft("-")
        InfoPanel.setCurrentLayer(1)
        InfoPanel.setCurrentTileTextureCount(0)
    end

    if event == Script.EVENT_TOOL_LEAVE then
        DotPreview.deactivate(TOOL_ID)
        closeEditor(true)
        CtrlPanel.destroyCtrlAction()
        InfoPanel.destroyInfoPanel()
        currentTarget = nil
    end
end
