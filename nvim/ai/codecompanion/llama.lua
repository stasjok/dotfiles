local adapter_utils = require("codecompanion.adapters.utils")
local config = require("codecompanion.config")

--- Transform llama-swap model list entry to CodeCompanion.Adapter.ModelChoice format
---@param model table The model entry from llama-swap /v1/models endpoint
---@return string id, CodeCompanion.Adapter.ModelChoice entry
function transform_from_llamaswap(model)
  local capabilities = model.capabilities or {}
  local meta = vim.tbl_get(model, "meta", "llamaswap") or {}
  local reasoning = meta.reasoning

  local opts = {
    can_reason = (reasoning and reasoning.supported) or false,
    can_use_tools = true,
    can_form_structured_outputs = true,
    has_vision = capabilities.vision or false,
  }

  -- Shape matches what the openrouter handler expects: { default, supported }
  if reasoning and reasoning.supported then
    opts.reasoning = {
      default = meta.default_reasoning_effort,
      supported = reasoning.efforts,
    }
  end

  return model.id,
    {
      formatted_name = model.name or model.id,
      meta = model.context_window and { context_window = model.context_window },
      opts = opts,
    }
end

local models_source = {
  name = "llamaswap",
  ---@param adapter CodeCompanion.HTTPAdapter
  ---@return string
  url = function(adapter)
    if not adapter.env_replaced then
      adapter_utils.get_env_vars(adapter, { timeout = config.adapters.opts.cmd_timeout })
    end
    return adapter.env_replaced.url .. "/v1/models"
  end,
  ---@param adapter CodeCompanion.HTTPAdapter
  ---@return table
  headers = function(adapter)
    if not adapter.env_replaced then
      adapter_utils.get_env_vars(adapter, { timeout = config.adapters.opts.cmd_timeout })
    end
    return adapter_utils.set_env_vars(adapter, adapter.headers)
  end,
  transform = transform_from_llamaswap,
}

---Resolve the selected model's options ({ reasoning = {...}, has_vision, ... })
---@param self CodeCompanion.HTTPAdapter
---@param opts? { async?: boolean }
---@return table
local function model_opts(self, opts)
  local entry = adapter_utils.model_choice(self, opts)
  return entry and entry.opts or {}
end

return require("codecompanion.adapters").extend("openai_legacy", {
  name = "llama-swap",
  formatted_name = "llama-swap",
  opts = {
    documents = false,
  },
  url = "${url}/v1/chat/completions",
  env = {
    url = function()
      return vim.env.LLAMACPP_HOST or "http://localhost:9931"
    end,
    api_key = "LLAMACPP_API_KEY",
  },
  handlers = {
    ---@param self CodeCompanion.HTTPAdapter
    ---@return boolean
    setup = function(self)
      -- Ask llama.cpp to return token usage
      if self.opts and self.opts.stream then
        self.parameters.stream_options = { include_usage = true }
      end

      -- Only send a reasoning effort the selected model supports
      local reasoning = model_opts(self, { async = false }).reasoning
      if
        self.parameters.reasoning_effort
        and reasoning
        and reasoning.supported
        and not vim.tbl_contains(reasoning.supported, self.parameters.reasoning_effort)
      then
        self.parameters.reasoning_effort = reasoning.default or reasoning.supported[1]
      end

      return require("codecompanion.adapters.http.openrouter").handlers.setup(self)
    end,
    ---@param self CodeCompanion.HTTPAdapter
    ---@param messages table Format is: { { role = "user", content = "Your prompt here" } }
    form_messages = function(self, messages)
      local result =
        require("codecompanion.adapters.http.openai_legacy").handlers.form_messages(self, messages)
      result.messages = vim
        .iter(result.messages)
        :map(function(m)
          m.reasoning_content = m.reasoning
          m.reasoning = nil
          return m
        end)
        :totable()
      return result
    end,
    form_reasoning = function(self, data)
      return require("codecompanion.adapters.http.deepseek").handlers.request.build_reasoning(
        self,
        { data = data }
      )
    end,
    parse_message_meta = function(self, data)
      return require("codecompanion.adapters.http.deepseek").handlers.response.parse_meta(
        self,
        { data = data }
      )
    end,
  },
  schema = {
    model = {
      default = "default",
      choices = function(self, opts)
        return require("codecompanion.adapters.utils.models.fetch").get(models_source, self, opts)
      end,
    },
    reasoning_effort = {
      enabled = function(self)
        return model_opts(self).can_reason or false
      end,
      default = function(self)
        return vim.tbl_get(model_opts(self), "reasoning", "default")
      end,
      choices = function(self)
        local supported = vim.tbl_get(model_opts(self), "reasoning", "supported")
        if supported then
          return vim.list_extend(vim.deepcopy(supported), { "none" })
        end
        return { "none" }
      end,
    },
    -- Default sampling parameters are configured per-model in llama-swap,
    -- so don't send them
    temperature = { default = function() end },
    top_p = { default = function() end },
    presence_penalty = { default = function() end },
    frequency_penalty = { default = function() end },
  },
})
