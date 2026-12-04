local M = {}

local afterClick
local getDropperHistory
local pendingDraftId
local DEFAULT_DROPPER_TOOL_ID = "$refined_place_it_00_dropperTool"
local TOOL_ID = "$refined_place_it_00_dropperTool"
local animationDraftCache = {}
local draftDisplayInfoCache = {}
local placeableDraftIdCache = {}
local relatedFrameDraftsCache = {}

local function displayPlaceToolAction()
    TheoTown.registerToolAction{
        icon = Icon.SETTINGS,
        name = TheoTown.translate("rpi_mainMenu_title"),
        onClick = function ()
            City.createDraftDrawer("$refined_place_it_00").select()
            GUI.get("cmdCloseTool"):click()
        end
    }

    TheoTown.registerToolAction{
        icon = Icon.CLOCK,
        name = TheoTown.translate("rpi_dropperTool_history"), --zh: 选择历史
        onClick = function ()
            pendingDraftId = pendingDraftId or getDropperHistory()[1]
            afterClick()
        end
    }
end

local MAX_DROPPER_HISTORY = 24
local DROPPER_HISTORY_KEY = "$refined_place_it_dropper_history"

getDropperHistory = function()
    local storage = Util.optStorage(City.getStorage(), DROPPER_HISTORY_KEY)

    storage.ids = storage.ids or {}
    
    return storage.ids
end

local function rememberDraft(draftId)
    local history = getDropperHistory()

    for i = #history, 1, -1 do
        if history[i] == draftId then
            table.remove(history, i)
        end
    end

    table.insert(history, 1, draftId)

    while #history > MAX_DROPPER_HISTORY do
        table.remove(history)
    end
end

local function getRoadDecorationAnimationDrafts(draft, draftId)
    local cached = animationDraftCache[draftId]
    if cached ~= nil then
        return cached
    end

    local animationDrafts = {}
    local seen = {}

    local function addAnimation(animationId)
        if type(animationId) ~= "string" or seen[animationId] then
            return
        end

        local animationDraft = Draft.getDraft(animationId)
        if animationDraft ~= nil then
            seen[animationId] = true
            animationDrafts[#animationDrafts + 1] = animationDraft
        end
    end

    local function addAnimationGroup(group)
        local entries = group

        if type(entries) == "table" and entries.id ~= nil then
            entries = { entries }
        end

        if type(entries) == "table" then
            for i = 1, #entries do
                local entry = entries[i]
                addAnimation(
                    type(entry) == "table" and entry.id or entry
                )
            end
        end
    end

    local okContent, content = pcall(function ()
        return draft:getContent()
    end)

    if okContent and type(content) == "string" then
        local okJson, decoded = pcall(Runtime.fromJson, content)
        if okJson and type(decoded) == "table" then
            content = decoded
        end
    end

    if okContent and type(content) == "table" then
        addAnimationGroup(content["animation fg"])
        addAnimationGroup(content.animation)
    end

    -- 内置道路装饰的 Animation Draft 通常按固定 ID 命名。
    -- 例如 $roaddeco_crosswalk00 -> $anim_roaddeco_crosswalk00_00。
    if #animationDrafts == 0 and
       string.sub(draftId, 1, 10) == "$roaddeco_" then
        local suffix = string.sub(draftId, 11)
        local bases = {}

        bases["$anim_roaddeco_" .. suffix] = true

        local withoutState = string.gsub(
            suffix,
            "_(open|closed)(%d%d)$",
            "%2"
        )
        if withoutState ~= suffix then
            bases["$anim_roaddeco_" .. withoutState] = true
        end

        for base in pairs(bases) do
            addAnimation(base)
            for frameIndex = 0, 15 do
                addAnimation(
                    base .. string.format("_%02d", frameIndex)
                )
            end
        end
    end

    -- 插件道路装饰的命名不固定。提取 ID 中有意义的名称片段，
    -- 再用最长且能命中的片段查找关联 Animation Draft。
    if #animationDrafts == 0 then
        local normalized = string.lower(draftId)
        normalized = string.gsub(normalized, "^%$", "")
        normalized = string.gsub(
            normalized,
            "_(open|closed)(%d%d)$",
            "%2"
        )

        local candidates = {}
        local excluded = {
            animation = true,
            roaddeco = true,
            semiautoadvver = true,
            decoration = true,
        }

        local function addCandidate(value)
            value = string.gsub(value or "", "[^%w]", "")
            if #value >= 5 and not excluded[value] then
                candidates[value] = true
            end
        end

        addCandidate(normalized)

        for segment in string.gmatch(
            normalized,
            "[%a%d]+"
        ) do
            addCandidate(segment)

            local stem = string.gsub(segment, "%d+$", "")
            if #stem >= 5 then
                addCandidate(stem)
            end

            local stripped = string.gsub(
                segment,
                "^(free|road|auto|semi)",
                ""
            )
            if stripped ~= segment then
                addCandidate(stripped)
                addCandidate(string.gsub(stripped, "%d+$", ""))
            end
        end

        local ordered = {}
        for candidate in pairs(candidates) do
            ordered[#ordered + 1] = candidate
        end
        table.sort(ordered, function (a, b)
            return #a > #b
        end)

        local drafts = Draft.getDrafts()

        for _, token in ipairs(ordered) do
            local found = false

            for i = 1, #drafts do
                local candidate = drafts[i]
                if candidate ~= nil then
                    local okAnimation, isAnimation = pcall(
                        candidate.isAnimation,
                        candidate
                    )
                    local okId, candidateId = pcall(function ()
                        return candidate:getId()
                    end)

                    if okAnimation and isAnimation and
                       okId and candidateId ~= nil and
                       string.find(
                           string.lower(tostring(candidateId)),
                           token,
                           1,
                           true
                       ) ~= nil then
                        addAnimation(tostring(candidateId))
                        found = true
                    end
                end
            end

            if found then
                break
            end
        end
    end

    animationDraftCache[draftId] = animationDrafts
    return animationDrafts
end

local function getFirstAnimationPreview(draft, draftId)
    local animationDrafts = getRoadDecorationAnimationDrafts(
        draft,
        draftId
    )

    for _, animationDraft in ipairs(animationDrafts) do
        local okFrame, frame = pcall(
            Draft.getFrame,
            animationDraft,
            1
        )
        if okFrame and frame ~= nil and frame > 0 then
            return frame
        end
    end

    return nil
end

local function isRoadDecorationDraft(draft)
    local okDecoration, isDecoration = pcall(
        draft.isRoadDecoration,
        draft
    )
    return okDecoration and isDecoration == true
end

local function getDraftDisplayInfo(draftId)
    local cached = draftDisplayInfoCache[draftId]
    if cached ~= nil then
        if cached == false then
            return nil
        end
        return cached[1], cached[2]
    end

    local draft = Draft.getDraft(draftId)
    if draft == nil then
        draftDisplayInfoCache[draftId] = false
        return nil
    end

    local _, frame = FavoriteDialog.getDraftAndFrame(draftId)
    if frame ~= nil then
        draftDisplayInfoCache[draftId] = { draft, frame }
        return draft, frame
    end

    if not isRoadDecorationDraft(draft) then
        draftDisplayInfoCache[draftId] = false
        return nil
    end

    local displayFrame =
        getFirstAnimationPreview(draft, draftId) or
        Icon.ROAD_DECORATION
    draftDisplayInfoCache[draftId] = { draft, displayFrame }

    return draft, displayFrame
end

local function resolveUsableDraft(draft)
    if draft == nil or draft == 0 then
        return nil, nil
    end

    local okId, draftId = pcall(function ()
        return draft:getId()
    end)

    if not okId or draftId == nil then
        return nil, nil
    end

    draftId = tostring(draftId)
    if draftId == "" or draftId == "0" then
        return nil, nil
    end

    local resolvedDraft = getDraftDisplayInfo(draftId)
    if resolvedDraft == nil then
        return nil, nil
    end

    return resolvedDraft, draftId
end

local function cleanDropperHistory()
    local history = getDropperHistory()

    for i = #history, 1, -1 do
        if getDraftDisplayInfo(history[i]) == nil then
            table.remove(history, i)
        end
    end
end

local function collectDraftsAt(x, y)
    local drafts = {}
    local seen = {}

    local function addDraft(draft)
        if draft == nil or draft == 0 then
            return
        end

        local resolvedDraft, draftId = resolveUsableDraft(draft)
        if resolvedDraft == nil or seen[draftId] then
            return
        end

        seen[draftId] = true
        drafts[#drafts + 1] = resolvedDraft
    end

    local function addRoadDecoration(draft)
        if draft == nil or draft == 0 or
           not isRoadDecorationDraft(draft) then
            return
        end

        addDraft(draft)

        local okId, draftId = pcall(function ()
            return draft:getId()
        end)
        if okId and draftId ~= nil then
            for _, animationDraft in ipairs(
                getRoadDecorationAnimationDrafts(
                    draft,
                    tostring(draftId)
                )
            ) do
                addDraft(animationDraft)
            end
        end
    end

    addDraft(Tile.getBuildingDraft(x, y))

    -- 高层优先；同一层先读取所有装饰，再读取道路本体。
    for level = 16, -2, -1 do
        local count = Tile.countRoadDecos(x, y, level)
        if count ~= nil and count > 0 then
            for index = count, 1, -1 do
                addRoadDecoration(
                    Tile.getRoadDeco(x, y, level, index)
                )
            end
        end

        addDraft(Tile.getRoadDraft(x, y, level))
    end

    return drafts
end

afterClick = function(returnToPlaceTool, parent)
    cleanDropperHistory()

    if pendingDraftId ~= nil then
        if getDraftDisplayInfo(pendingDraftId) == nil then
            pendingDraftId = nil
        end
    end

    local actions
    local dropperToolGUI
    local selectionMode = returnToPlaceTool and
        parent ~= nil and
        parent.textField ~= nil and
        parent.preview ~= nil
    local returnToolId = parent and parent.returnToolId or
        DEFAULT_DROPPER_TOOL_ID

    if returnToPlaceTool then
        actions = {
            {
                icon = Icon.BACKWARD,
                text = TheoTown.translate("rpi_toolAction_return"),
                onClick = function ()
                    dropperToolGUI:close()
                    City.createDraftDrawer(returnToolId, true).select()
                end
            }
        }
    else
        actions = {
            {
                icon = Icon.BACKWARD,
                text = TheoTown.translate("rpi_mainMenu_title"),
                onClick = function ()
                    City.createDraftDrawer("$refined_place_it_00").select()
                end
            },
            {
                icon = Icon.OK,
                text = TheoTown.translate("rpi_dropperTool_continuePicker"),
                golden = true,
                autoClose = true
            }
        }
    end

    dropperToolGUI = GUI.createDialog{
        icon = Icon.EYE_DROPPER,
        closeable = true,
        pause = true,
        title = TheoTown.translate("rpi_dropperTool"),
        text = TheoTown.translate("rpi_dropperTool_currentItem"),
        actions = actions,
        h = 280
    }

    local dropperToolGUI_textField = dropperToolGUI.content:addTextField{
        text = "",
        h = 30,
        w = -41,
        x = 10,
        y = 20,
    }

    local dropperToolGUI_listBox = dropperToolGUI.content:addListBox{
        w = -10,
        h = -10,
        x = 10,
        y = 52,
        listboxSelectable = true,
    }
    dropperToolGUI_textField:setText(pendingDraftId or "")

    for _, historyDraftId in ipairs(getDropperHistory()) do
        local historyDraft, historyFrame = getDraftDisplayInfo(
            historyDraftId
        )

        if historyDraft ~= nil then
            local item = dropperToolGUI_listBox:addCanvas{
                h = 30,
                listboxSelectable = true,
                onClick = function()
                    dropperToolGUI_textField:setText(historyDraftId)
                end
            }

            local icon = item:addIcon{
                w = 30,
                x = 5,
                icon = historyFrame
            }
            icon:setAlignment(0, 0.5)

            local label = item:addLabel{
                x = 35,
                w = -70,
                text = historyDraftId
            }
            label:setAlignment(0, 0.5)

            item:addButton{
                x = -35,
                width = 30,
                icon = Icon.STAR,
                onClick = function ()
                    FavoriteDialog.addFavoriteWithToast(historyDraftId)
                end
            }
        end
    end

    local dropperToolGUI_copy2Clipboard = dropperToolGUI.content:addButton{
        icon = selectionMode and Icon.OK or Icon.COPY,
        x = -40,
        y = 20,
        h = 30,
        w = 20,
        onClick = function()
            if selectionMode then
                local draft = Draft.getDraft(dropperToolGUI_textField:getText())

                if draft == nil then
                    Debug.toast(TheoTown.translate("rpi_draft_invalid"))
                    return
                end

                FavoriteDialog.applyDraftSelection(
                    parent.textField,
                    parent.preview,
                    draft:getId()
                )

                dropperToolGUI:close()

                if parent.onDraftSelected ~= nil then
                    parent.onDraftSelected(draft:getId())
                end

                return
            end

            Runtime.setClipboard(dropperToolGUI_textField:getText())
            Debug.toast(TheoTown.translate("rpi_copy_2_clipboard"))
        end
    }
end

function script:click(x, y)
    local drafts = collectDraftsAt(x, y)

    if #drafts == 0 then
        return
    end

    -- 逆序写入历史，使第一个捕获的 Draft 保持在列表最上方。
    for i = #drafts, 1, -1 do
        rememberDraft(drafts[i]:getId())
    end

    pendingDraftId = drafts[1]:getId()

    afterClick()
end

function script:draw(tileX, tileY, hoverX, hoverY)
    DotPreview.track(TOOL_ID, tileX, tileY, hoverX, hoverY)
end

function script:drawCity()
    DotPreview.drawCity(TOOL_ID)
end

-- History Storage
function script:leaveCity()
    City.getStorage()[DROPPER_HISTORY_KEY] = nil
    pendingDraftId = nil
end

function script:event(x, y, level, event, source)
    if event == Script.EVENT_TOOL_ENTER then
        DotPreview.activate(TOOL_ID)

        -- Tool Icon Get
        local draft = assert(Draft.getDraft("$refined_place_it_00_dropperTool"))
        Draft.setFrame(draft, 1, Icon.EYE_DROPPER)

        displayPlaceToolAction()
    end

    if event == Script.EVENT_TOOL_LEAVE then
        DotPreview.deactivate(TOOL_ID)
    end
end

function M.back2DropperRecordDialog(parent)
    pendingDraftId = pendingDraftId or getDropperHistory()[1]
    afterClick(true, parent)
end

function M.getLatestDraftId()
    return pendingDraftId or getDropperHistory()[1]
end

function M.getPlaceableDraftId(draftId)
    local cached = placeableDraftIdCache[draftId]
    if cached ~= nil then
        return cached or nil
    end

    local draft = Draft.getDraft(draftId)

    if draft == nil then
        placeableDraftIdCache[draftId] = false
        return nil
    end

    local okFrame, frame = pcall(Draft.getFrame, draft, 1)
    if okFrame and frame ~= nil and frame > 0 then
        placeableDraftIdCache[draftId] = draftId
        return draftId
    end

    if not isRoadDecorationDraft(draft) then
        placeableDraftIdCache[draftId] = false
        return nil
    end

    for _, animationDraft in ipairs(
        getRoadDecorationAnimationDrafts(draft, draftId)
    ) do
        local okAnimationFrame, animationFrame = pcall(
            Draft.getFrame,
            animationDraft,
            1
        )
        if okAnimationFrame and
           animationFrame ~= nil and
           animationFrame > 0 then
            local animationDraftId = animationDraft:getId()
            placeableDraftIdCache[draftId] = animationDraftId
            return animationDraftId
        end
    end

    placeableDraftIdCache[draftId] = false
    return nil
end

function M.getRelatedFrameDrafts(draftId)
    local cached = relatedFrameDraftsCache[draftId]
    if cached ~= nil then
        return cached
    end

    local draft = Draft.getDraft(draftId)
    if draft == nil then
        relatedFrameDraftsCache[draftId] = {}
        return relatedFrameDraftsCache[draftId]
    end

    local frameDrafts = {}
    local okFrame, frame = pcall(Draft.getFrame, draft, 1)

    if okFrame and frame ~= nil and frame > 0 then
        frameDrafts[1] = draft
    elseif isRoadDecorationDraft(draft) then
        for _, animationDraft in ipairs(
            getRoadDecorationAnimationDrafts(draft, draftId)
        ) do
            local okAnimationFrame, animationFrame = pcall(
                Draft.getFrame,
                animationDraft,
                1
            )
            if okAnimationFrame and
               animationFrame ~= nil and
               animationFrame > 0 then
                frameDrafts[#frameDrafts + 1] = animationDraft
            end
        end
    end

    relatedFrameDraftsCache[draftId] = frameDrafts
    return frameDrafts
end

DropperToolLink = M
return M
