local PAGE_SIZE = 20
local SCAN_MIN_PER_UPDATE = 4
local SCAN_MAX_PER_UPDATE = 16
local SCAN_TIME_BUDGET = 0.004
local SCAN_UI_REFRESH_BATCHES = 6

local indexToolDialog
local indexSearchField
local indexListBox
local indexPageLabel
local indexStatusLabel
local indexPreviousButton
local indexNextButton

local indexPageItems = Array()
local selectedDraftId
local currentPage = 1
local lastSearchQuery
local allDrafts = {}
local draftCursor = 1
local scanInitialized = false
local scanComplete = false
local scanUiBatches = 0
local renderedPageResultCount = 0
local indexedDraftCount = 0
local resultCount = 0
local draftRefs = {}
local draftIds = {}
local draftSearchTexts = {}
local resultIndices = {}
local refreshResults

local function tr(key, ...)
    local text = TheoTown.translate(key)

    if select("#", ...) == 0 then
        return text
    end

    local ok, result = pcall(string.format, text, ...)
    return ok and result or text
end

local function safeDraftText(draft, methodName)
    local ok, value = pcall(function ()
        return draft[methodName](draft)
    end)

    if ok and value ~= nil then
        return tostring(value)
    end

    return ""
end

local function resolvePreviewFrame(draft)
    local okFrameCount, frameCount = pcall(function ()
        return draft:getFrameCount()
    end)

    if okFrameCount and frameCount ~= nil and frameCount > 0 then
        local okFrame, frame = pcall(Draft.getFrame, draft, 1)
        if okFrame and frame ~= nil and frame > 0 then
            return frame
        end
    end

    local okPreviewCount, previewCount = pcall(function ()
        return draft:getPreviewFrameCount()
    end)

    if okPreviewCount and
       previewCount ~= nil and
       previewCount > 0 then
        local okFrame, frame = pcall(function ()
            return draft:getPreviewFrame(1)
        end)
        if okFrame and frame ~= nil and frame > 0 then
            return frame
        end
    end

    return Icon.REGION_SHOW
end

local function indexDraft(draft)
    if draft == nil then
        return nil
    end

    local id = safeDraftText(draft, "getId")
    local okFrameCount, frameCount = pcall(function ()
        return draft:getFrameCount()
    end)
    local hasFrames = okFrameCount and
        frameCount ~= nil and
        frameCount > 0
    local hasPreviewFrames = false

    if not hasFrames then
        local okPreviewCount, previewCount = pcall(function ()
            return draft:getPreviewFrameCount()
        end)
        hasPreviewFrames = okPreviewCount and
            previewCount ~= nil and
            previewCount > 0
    end

    if id == "" or (not hasFrames and not hasPreviewFrames) then
        return nil
    end

    local title = safeDraftText(draft, "getTitle")
    local draftType = safeDraftText(draft, "getType")

    indexedDraftCount = indexedDraftCount + 1
    draftRefs[indexedDraftCount] = draft
    draftIds[indexedDraftCount] = id
    draftSearchTexts[indexedDraftCount] = string.lower(
        id .. " " .. title .. " " .. draftType
    )

    return indexedDraftCount
end

local function matchesSearch(draftIndex, query)
    return query == "" or
        string.find(
            draftSearchTexts[draftIndex],
            query,
            1,
            true
        ) ~= nil
end

local function currentPageHasUnrenderedRows()
    local firstIndex = (currentPage - 1) * PAGE_SIZE
    local visibleCount = math.min(
        PAGE_SIZE,
        math.max(0, resultCount - firstIndex)
    )
    return renderedPageResultCount < visibleCount
end

local function updateStatusAndPaging()
    if indexPageLabel == nil or indexStatusLabel == nil then
        return
    end

    local totalPages = math.max(
        1,
        math.ceil(resultCount / PAGE_SIZE)
    )
    currentPage = math.max(1, math.min(currentPage, totalPages))

    indexPageLabel:setText(currentPage .. " / " .. totalPages)
    indexPreviousButton:setEnabled(currentPage > 1)
    indexNextButton:setEnabled(currentPage < totalPages)

    if scanComplete then
        indexStatusLabel:setText(
            tr("rpi_index_result_count", resultCount)
        )
    else
        indexStatusLabel:setText(
            tr("rpi_index_scan_progress", resultCount)
        )
    end
end

-- 每帧只处理少量 Draft。慢设备至少处理 4 个，快设备最多 16 个，
-- 避免打开搜索工具时同步遍历全部 Draft 导致界面卡死。
local function processDraftIndex()
    if scanComplete or indexToolDialog == nil then
        return
    end

    if not scanInitialized then
        allDrafts = Draft.getDrafts()
        draftCursor = 1
        scanInitialized = true

        if #allDrafts == 0 then
            scanComplete = true
            refreshResults(false)
            return
        end
    end

    local startedAt = os.clock()
    local processed = 0
    local addedResult = false

    while draftCursor <= #allDrafts do
        local draftIndex = indexDraft(allDrafts[draftCursor])
        if draftIndex ~= nil and
           matchesSearch(draftIndex, lastSearchQuery or "") then
            resultCount = resultCount + 1
            resultIndices[resultCount] = draftIndex
            addedResult = true
        end
        draftCursor = draftCursor + 1
        processed = processed + 1

        if processed >= SCAN_MAX_PER_UPDATE then
            break
        end
        if processed >= SCAN_MIN_PER_UPDATE and
           os.clock() - startedAt >= SCAN_TIME_BUDGET then
            break
        end
    end

    if draftCursor > #allDrafts then
        scanComplete = true
        updateStatusAndPaging()

        if resultCount == 0 or
           currentPageHasUnrenderedRows() then
            refreshPage()
        end
        return
    end

    if addedResult and currentPageHasUnrenderedRows() then
        refreshPage()
        return
    end

    scanUiBatches = scanUiBatches + 1
    if addedResult or
       scanUiBatches >= SCAN_UI_REFRESH_BATCHES then
        scanUiBatches = 0
        updateStatusAndPaging()
    end
end

local function clearPageItems()
    -- 翻页、搜索和关闭都先销毁当前动态行，避免跨页累积 UI 节点。
    for i = #indexPageItems, 1, -1 do
        local item = indexPageItems[i]
        if item ~= nil then
            pcall(item.delete, item)
        end
    end

    indexPageItems:clear()

    if indexListBox ~= nil then
        pcall(indexListBox.setShiftY, indexListBox, 0)
    end
end

local function refreshPage()
    if indexListBox == nil then
        return
    end

    clearPageItems()

    updateStatusAndPaging()

    if resultCount == 0 then
        selectedDraftId = nil
        renderedPageResultCount = 0

        local emptyLabel = indexListBox:addLabel{
            text = scanComplete
                and tr("rpi_index_empty")
                or tr("rpi_index_scanning"),
            h = 30,
            w = -10,
        }

        emptyLabel:setAlignment(0.5, 0.5)
        indexPageItems:add(emptyLabel)
        return
    end

    local firstIndex = (currentPage - 1) * PAGE_SIZE + 1
    local lastIndex = math.min(
        firstIndex + PAGE_SIZE - 1,
        resultCount
    )
    renderedPageResultCount = math.max(0, lastIndex - firstIndex + 1)

    for i = firstIndex, lastIndex do
        local draftIndex = resultIndices[i]
        local draftId = draftIds[draftIndex]
        local item = indexListBox:addCanvas{
            h = 30,
            listboxSelectable = true,
            onClick = function ()
                selectedDraftId = draftId
            end,
        }
        indexPageItems:add(item)

        local icon = item:addIcon{
            w = 30,
            x = 5,
            icon = resolvePreviewFrame(draftRefs[draftIndex]),
        }
        icon:setAlignment(0, 0.5)

        local label = item:addLabel{
            x = 35,
            w = -70,
            text = draftId,
        }
        label:setAlignment(0, 0.5)

        item:addButton{
            x = -35,
            width = 30,
            icon = Icon.STAR,
            onClick = function ()
                FavoriteDialog.addFavoriteWithToast(draftId)
            end,
        }
    end
end

refreshResults = function (resetPage)
    local query = string.lower(
        indexSearchField:getText() or ""
    )
    lastSearchQuery = query
    resultCount = 0

    for i = 1, indexedDraftCount do
        if matchesSearch(i, query) then
            resultCount = resultCount + 1
            resultIndices[resultCount] = i
        end
    end

    if resetPage then
        currentPage = 1
        -- 查询条件变化后不能保留一个已经不在结果里的旧选择。
        selectedDraftId = nil
    end

    refreshPage()
end

local function releaseIndexMenu()
    clearPageItems()

    indexToolDialog = nil
    indexSearchField = nil
    indexListBox = nil
    indexPageLabel = nil
    indexStatusLabel = nil
    indexPreviousButton = nil
    indexNextButton = nil

    selectedDraftId = nil
    currentPage = 1
    lastSearchQuery = nil
    allDrafts = {}
    draftCursor = 1
    scanInitialized = false
    scanComplete = false
    scanUiBatches = 0
    renderedPageResultCount = 0
    indexedDraftCount = 0
    resultCount = 0
    draftRefs = {}
    draftIds = {}
    draftSearchTexts = {}
    resultIndices = {}
end

local function destroyIndexMenu()
    local dialog = indexToolDialog

    releaseIndexMenu()

    if dialog ~= nil then
        pcall(dialog.close, dialog)
    end
end

local function returnToMainMenu()
    destroyIndexMenu()
    City.createDraftDrawer("$refined_place_it_00").select()
end

local function applySelectedDraft()
    if selectedDraftId == nil then
        Debug.toast(TheoTown.translate("rpi_draft_invalid"))
        return
    end

    local draft, frame = FavoriteDialog.getDraftAndFrame(
        selectedDraftId
    )

    if draft == nil or frame == nil then
        Debug.toast(TheoTown.translate("rpi_draft_invalid"))
        return
    end

    if PlaceToolLink == nil or
       PlaceToolLink.setPendingDraft == nil or
       not PlaceToolLink.setPendingDraft(draft:getId()) then
        Debug.toast(tr("rpi_index_sync_failed"))
        return
    end

    destroyIndexMenu()
    City.createDraftDrawer(
        "$refined_place_it_00_placeTool",
        true
    ).select()
end

local function openIndexMenu()
    destroyIndexMenu()
    GUI.get("cmdCloseTool"):click()

    allDrafts = {}
    draftRefs = {}
    draftIds = {}
    draftSearchTexts = {}
    resultIndices = {}
    selectedDraftId = nil
    currentPage = 1
    draftCursor = 1
    scanInitialized = false
    scanComplete = false
    scanUiBatches = 0
    renderedPageResultCount = 0
    indexedDraftCount = 0
    resultCount = 0

    indexToolDialog = GUI.createDialog{
        icon = Icon.EYE,
        title = TheoTown.translate("rpi_indexTool"),
        text = tr("rpi_index_text"),
        closeable = true,
        height = 280,
        pause = true,
        onUpdate = processDraftIndex,
        onClose = releaseIndexMenu,
        actions = {
            {
                icon = Icon.CANCEL,
                text = Translation.control_cancel,
                autoClose = false,
                onClick = returnToMainMenu,
            },
            {
                icon = Icon.OK,
                text = Translation.control_ok,
                golden = true,
                autoClose = false,
                onClick = applySelectedDraft,
            },
        },
    }

    indexSearchField = indexToolDialog.content:addTextField{
        text = "",
        hint = tr("rpi_index_search_hint"),
        h = 30,
        w = -10,
        x = 10,
        y = 20,
        onUpdate = function ()
            local query = string.lower(
                indexSearchField:getText() or ""
            )
            if query ~= lastSearchQuery then
                lastSearchQuery = query
                selectedDraftId = nil

                refreshResults(true)
            end
        end,
    }

    indexListBox = indexToolDialog.content:addListBox{
        w = -10,
        h = 120,
        x = 10,
        y = 52,
        listboxSelectable = true,
    }

    indexPreviousButton = indexToolDialog.content:addButton{
        h = 30,
        w = 30,
        y = 173,
        x = 10,
        icon = Icon.PREVIOUS,
        onClick = function ()
            currentPage = currentPage - 1
            refreshPage()
        end,
    }

    indexPageLabel = indexToolDialog.content:addLabel{
        h = 30,
        w = -40,
        y = 173,
        x = 40,
        text = "1 / 1",
    }
    indexPageLabel:setAlignment(0.5, 0.5)

    indexNextButton = indexToolDialog.content:addButton{
        h = 30,
        w = 30,
        y = 173,
        x = -40,
        icon = Icon.NEXT,
        onClick = function ()
            currentPage = currentPage + 1
            refreshPage()
        end,
    }

    indexStatusLabel = indexToolDialog.content:addLabel{
        h = 20,
        w = -10,
        x = 10,
        y = 204,
        text = tr("rpi_index_result_count", 0),
    }
    indexStatusLabel:setAlignment(0, 0.5)

    refreshResults(true)
end

function script:event(x, y, level, event, source)
    if event == Script.EVENT_TOOL_ENTER then
        openIndexMenu()
    end

    if event == Script.EVENT_TOOL_LEAVE then
        destroyIndexMenu()
    end
end

function script:leaveCity()
    destroyIndexMenu()
end
