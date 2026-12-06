local adapter_utils = require("codecompanion.adapters.utils")
local config = require("codecompanion.config")

--- Transform llama-swap model list entry to CodeCompanion.Adapter.ModelChoice format
---@param model table The model entry from llama-swap /v1/models endpoint
---@return string id, CodeCompanion.Adapter.ModelChoice entry
function transform_from_llamaswap(model)
  local capabilities = model.capabilities or {}
  local reasoning = vim.tbl_get(model, "meta", "llamaswap", "reasoning")

  local opts = {
    can_reason = true,
    can_use_tools = true,
    can_form_structured_outputs = true,
    has_vision = capabilities.vision or false,
  }

  -- Shape matches what the openrouter handler expects: { default, supported }
  if reasoning and reasoning.supported_efforts then
    opts.reasoning = {
      default = reasoning.default_effort,
      supported = reasoning.supported_efforts,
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
---@return table|nil
local function model_opts(self, opts)
  local entry = adapter_utils.model_choice(self, opts)
  return entry and entry.opts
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
      local opts = model_opts(self, { async = false })
      local reasoning = opts and opts.reasoning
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
      enabled = true,
      default = function(self)
        local opts = model_opts(self)
        return (opts and opts.reasoning and opts.reasoning.default) or "default"
      end,
      choices = function(self)
        local opts = model_opts(self)
        if opts and opts.reasoning and opts.reasoning.supported then
          return opts.reasoning.supported
        end
        return { "default", "minimal", "low", "medium", "high", "xhigh", "max", "none" }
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
