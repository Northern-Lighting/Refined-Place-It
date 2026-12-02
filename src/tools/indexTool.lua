local PAGE_SIZE = 20

local indexToolDialog
local indexSearchField
local indexListBox
local indexPageLabel
local indexStatusLabel
local indexPreviousButton
local indexNextButton

local indexPageItems = Array()
local draftEntries = {}
local searchResults = {}
local selectedDraftId
local currentPage = 1
local lastSearchQuery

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

-- 只有 indexTool 打开时才扫描 Draft，避免插件启动阶段做无用的全量搜索。
local function buildDraftIndex()
    local entries = {}
    local drafts = Draft.getDrafts()

    for i = 1, #drafts do
        local draft = drafts[i]

        if draft ~= nil then
            local id = safeDraftText(draft, "getId")
            local okFrameCount, frameCount = pcall(function ()
                return draft:getFrameCount()
            end)
            local okPreviewCount, previewCount = pcall(function ()
                return draft:getPreviewFrameCount()
            end)
            local hasFrames = okFrameCount and
                frameCount ~= nil and
                frameCount > 0
            local hasPreviewFrames = okPreviewCount and
                previewCount ~= nil and
                previewCount > 0

            if id ~= "" and (hasFrames or hasPreviewFrames) then
                local title = safeDraftText(draft, "getTitle")
                local draftType = safeDraftText(draft, "getType")

                entries[#entries + 1] = {
                    draft = draft,
                    id = id,
                    searchText = string.lower(
                        id .. " " .. title .. " " .. draftType
                    ),
                }
            end
        end
    end

    table.sort(entries, function (a, b)
        return a.searchText < b.searchText
    end)

    return entries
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

    local totalPages = math.max(
        1,
        math.ceil(#searchResults / PAGE_SIZE)
    )
    currentPage = math.max(1, math.min(currentPage, totalPages))

    indexPageLabel:setText(currentPage .. " / " .. totalPages)
    indexPreviousButton:setEnabled(currentPage > 1)
    indexNextButton:setEnabled(currentPage < totalPages)
    indexStatusLabel:setText(
        tr("rpi_index_result_count", #searchResults)
    )

    if #searchResults == 0 then
        selectedDraftId = nil

        local emptyLabel = indexListBox:addLabel{
            text = tr("rpi_index_empty"),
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
        #searchResults
    )

    for i = firstIndex, lastIndex do
        local entry = searchResults[i]
        local item = indexListBox:addCanvas{
            h = 30,
            listboxSelectable = true,
            onClick = function ()
                selectedDraftId = entry.id
            end,
        }
        indexPageItems:add(item)

        local icon = item:addIcon{
            w = 30,
            x = 5,
            icon = resolvePreviewFrame(entry.draft),
        }
        icon:setAlignment(0, 0.5)

        local label = item:addLabel{
            x = 35,
            w = -70,
            text = entry.id,
        }
        label:setAlignment(0, 0.5)

        item:addButton{
            x = -35,
            width = 30,
            icon = Icon.STAR,
            onClick = function ()
                FavoriteDialog.addFavoriteWithToast(entry.id)
            end,
        }
    end
end

local function refreshResults(resetPage)
    local query = string.lower(
        indexSearchField:getText() or ""
    )
    lastSearchQuery = query
    searchResults = {}

    for i = 1, #draftEntries do
        local entry = draftEntries[i]
        if query == "" or
           string.find(entry.searchText, query, 1, true) ~= nil then
            searchResults[#searchResults + 1] = entry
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

    draftEntries = {}
    searchResults = {}
    selectedDraftId = nil
    currentPage = 1
    lastSearchQuery = nil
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
    GUI.get("cmdCloseTool"):click()

    draftEntries = buildDraftIndex()
    searchResults = {}
    selectedDraftId = nil
    currentPage = 1

    indexToolDialog = GUI.createDialog{
        icon = Icon.EYE,
        title = TheoTown.translate("rpi_indexTool"),
        text = tr("rpi_index_text"),
        closeable = true,
        height = 280,
        pause = true,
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
            local query = indexSearchField:getText() or ""
            if query ~= lastSearchQuery then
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
