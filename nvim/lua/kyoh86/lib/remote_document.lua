local M = {}
function M.new(adapter)
  local engine, documents = {}, {}
  local function read(buf, name)
    local old = documents[buf]
    if old and old.saving then
      error("Wait for the service save before reloading", 0)
    end
    if old and old.cancel then
      old.cancel()
    end
    local route = adapter.route(name)
    local document = { route = route }
    documents[buf] = document
    local options = vim.bo[buf]
    options.buftype, options.swapfile, options.bufhidden = "acwrite", false, "hide"
    options.modifiable, options.readonly = false, true
    document.cancel = adapter.request(route, "read", nil, function(err, result)
      if documents[buf] ~= document or not vim.api.nvim_buf_is_valid(buf) then
        return
      end
      document.cancel = nil
      if err then
        vim.notify(err, vim.log.levels.ERROR)
        return
      end
      options.modifiable, options.readonly = true, false
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, adapter.render(route, result.fields))
      options.modified = false
      document.original = result.fields
      adapter.update(buf, route, result)
    end)
  end

  local function write(buf)
    local document = documents[buf]
    if not document or not document.original then
      error("Wait for the document to load before saving", 0)
    end
    if document.saving then
      error("A service save is already in progress", 0)
    end
    if document.uncertain then
      error(adapter.uncertain_message or "Creation result is unknown; check the remote service", 0)
    end
    local route = document.route
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local fields = adapter.parse(lines)
    local tick = vim.api.nvim_buf_get_changedtick(buf)
    document.saving = true
    -- Keep modified until the exact submitted contents have been acknowledged.
    vim.bo[buf].modified = true
    document.cancel = adapter.request(route, "write", { fields = fields, original = document.original }, function(err, result)
      if documents[buf] ~= document or not vim.api.nvim_buf_is_valid(buf) then
        return
      end
      document.cancel, document.saving = nil, false
      if err then
        -- A lost create response may already have created a post. Never silently duplicate it.
        if result and result.uncertain then
          document.uncertain = true
        end
        vim.notify(err, vim.log.levels.ERROR)
        return
      end
      document.original = result.fields
      adapter.update(buf, route, result)
      if vim.api.nvim_buf_get_changedtick(buf) == tick then
        if not vim.deep_equal(fields, result.fields) then
          vim.api.nvim_buf_set_lines(buf, 0, -1, false, adapter.render(route, result.fields))
        end
        vim.bo[buf].modified = false
      end
      vim.notify("Service document saved")
    end)
  end

  function engine.change(buf, resource, payload)
    local document = documents[buf]
    if not document or not document.original then
      vim.notify("Open a document first", vim.log.levels.WARN)
      return
    end
    if document.saving then
      vim.notify("A service save is already in progress", vim.log.levels.WARN)
      return
    end
    document.saving = true
    document.cancel = adapter.request(document.route, resource, payload, function(err, result)
      if documents[buf] ~= document or not vim.api.nvim_buf_is_valid(buf) then
        return
      end
      document.cancel, document.saving = nil, false
      if err then
        vim.notify(err, vim.log.levels.ERROR)
      else
        adapter.update(buf, document.route, result)
      end
    end)
  end

  function engine.setup()
    local group = vim.api.nvim_create_augroup("kyoh86.remote_document." .. adapter.name, { clear = true })
    local patterns = adapter.pattern
    vim.api.nvim_create_autocmd("BufReadCmd", {
      group = group,
      pattern = patterns,
      callback = function(event)
        read(event.buf, event.match)
      end,
    })
    vim.api.nvim_create_autocmd("BufWriteCmd", {
      group = group,
      pattern = patterns,
      callback = function(event)
        write(event.buf)
      end,
    })
    vim.api.nvim_create_autocmd({ "BufUnload", "BufWipeout" }, {
      group = group,
      callback = function(event)
        local document = documents[event.buf]
        documents[event.buf] = nil
        if document and document.cancel then
          document.cancel()
        end
      end,
    })
    vim.api.nvim_create_autocmd("QuitPre", {
      group = group,
      callback = function()
        for buf, document in pairs(documents) do
          if document.saving and vim.api.nvim_buf_is_valid(buf) then
            error("Wait for the service save before quitting; use :bdelete! to explicitly discard the buffer", 0)
          end
        end
      end,
    })
  end
  return engine
end
return M
