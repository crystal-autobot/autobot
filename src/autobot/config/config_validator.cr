require "./schema"
require "./validator_common"

module Autobot::Config
  # Configuration validator
  # Checks for configuration issues like missing providers, invalid channel auth, etc.
  module ConfigValidator
    include ValidatorCommon

    # Validate configuration settings
    def self.validate(
      config : Config,
      include_provider_presence : Bool = true,
      include_transcription : Bool = true,
    ) : Array(Issue)
      issues = [] of Issue

      issues.concat(check_provider_presence(config)) if include_provider_presence
      issues.concat(check_thinking_config(config))
      issues.concat(check_channel_auth(config))
      issues.concat(check_gateway_binding(config))
      issues.concat(check_transcription(config)) if include_transcription
      issues.concat(check_rate_limits(config))

      issues
    end

    private def self.check_rate_limits(config : Config) : Array(Issue)
      issues = [] of Issue
      rate_limit = config.tools.try(&.rate_limit)
      return issues unless rate_limit

      if global = rate_limit.global
        validate_rate_limit_entry(issues, "tools.rate_limit.global", global)
      end

      if session = rate_limit.session
        validate_rate_limit_entry(issues, "tools.rate_limit.session", session)
      end

      rate_limit.per_tool.try(&.each do |name, limit|
        validate_rate_limit_entry(issues, "tools.rate_limit.per_tool.#{name}", limit)
      end)

      issues
    end

    private def self.validate_rate_limit_entry(issues : Array(Issue), path : String, limit : ToolRateLimitConfig) : Nil
      if limit.max_calls <= 0
        issues << Issue.new(
          severity: Severity::Error,
          message: "Invalid #{path}.max_calls '#{limit.max_calls}'. Must be greater than 0."
        )
      end

      if limit.window_seconds <= 0
        issues << Issue.new(
          severity: Severity::Error,
          message: "Invalid #{path}.window_seconds '#{limit.window_seconds}'. Must be greater than 0."
        )
      end
    end

    private def self.check_transcription(config : Config) : Array(Issue)
      issues = [] of Issue
      return issues if config.transcription.provider_known?

      issues << Issue.new(
        severity: Severity::Error,
        message: "Unknown transcription provider '#{config.transcription.provider}'. Use one of: #{TranscriptionConfig::PROVIDERS.join(", ")}."
      )
      issues
    end

    # Check that at least one LLM provider is configured
    private def self.check_provider_presence(config : Config) : Array(Issue)
      issues = [] of Issue

      providers = config.providers
      return issues unless providers

      unless providers.any_configured?
        issues << Issue.new(
          severity: Severity::Error,
          message: "No LLM provider configured. Add at least one API key to .env file " \
                   "(e.g., ANTHROPIC_API_KEY, OPENAI_API_KEY, or AWS credentials)."
        )
      end

      issues
    end

    private def self.check_thinking_config(config : Config) : Array(Issue)
      issues = [] of Issue

      providers = config.providers
      return issues unless providers

      {% for provider in %w[anthropic openai openrouter deepseek groq kimi vllm duckai] %}
        if providers.{{ provider.id }}.try(&.thinking)
          issues << Issue.new(
            severity: Severity::Warning,
            message: "providers.{{ provider.id }}.thinking is only supported for gemini and will be ignored."
          )
        end
      {% end %}

      if thinking = providers.gemini.try(&.thinking)
        issues.concat(check_gemini_thinking(thinking))
      end

      issues
    end

    private def self.check_gemini_thinking(thinking : ThinkingConfig) : Array(Issue)
      issues = [] of Issue
      level = thinking.level
      budget = thinking.budget

      if level && budget
        issues << Issue.new(
          severity: Severity::Error,
          message: "providers.gemini.thinking cannot set both 'level' and 'budget'."
        )
      end

      if level && !Providers::GeminiProvider::THINKING_LEVELS.includes?(level.downcase)
        issues << Issue.new(
          severity: Severity::Error,
          message: "Unknown Gemini thinking level '#{level}'. Use one of: #{Providers::GeminiProvider::THINKING_LEVELS.join(", ")}."
        )
      end

      if budget && budget < -1
        issues << Issue.new(
          severity: Severity::Error,
          message: "Invalid Gemini thinking budget '#{budget}'. Must be -1 or greater."
        )
      end

      issues
    end

    # Check channel authentication configuration
    private def self.check_channel_auth(config : Config) : Array(Issue)
      issues = [] of Issue

      channels = config.channels
      return issues unless channels

      if telegram = channels.telegram
        issues.concat(check_telegram_auth(telegram))
      end

      if slack = channels.slack
        issues.concat(check_slack_auth(slack))
      end

      if whatsapp = channels.whatsapp
        issues.concat(check_whatsapp_auth(whatsapp))
      end

      issues
    end

    # Check Telegram channel authentication
    private def self.check_telegram_auth(telegram : TelegramConfig) : Array(Issue)
      issues = [] of Issue
      return issues unless telegram.enabled?

      if telegram.token.empty? || telegram.token.includes?("${")
        issues << Issue.new(
          severity: Severity::Warning,
          message: "Telegram is enabled but token is not set. " \
                   "Add TELEGRAM_BOT_TOKEN to .env file."
        )
      elsif telegram.allow_from.empty?
        issues << Issue.new(
          severity: Severity::Warning,
          message: "Telegram is enabled but allow_from is empty (denies all messages). " \
                   "Add Telegram user IDs to allow_from array, or use [\"*\"] to allow all."
        )
      end

      issues
    end

    # Check Slack channel authentication
    private def self.check_slack_auth(slack : SlackConfig) : Array(Issue)
      issues = [] of Issue
      return issues unless slack.enabled?

      if slack.bot_token.empty? || slack.bot_token.includes?("${")
        issues << Issue.new(
          severity: Severity::Warning,
          message: "Slack is enabled but bot_token is not set. " \
                   "Add SLACK_BOT_TOKEN to .env file."
        )
      elsif slack.allow_from.empty?
        issues << Issue.new(
          severity: Severity::Warning,
          message: "Slack is enabled but allow_from is empty (denies all messages). " \
                   "Add Slack user IDs to allow_from array, or use [\"*\"] to allow all."
        )
      end

      if dm = slack.dm
        if dm.enabled? && dm.allow_from.empty? && dm.policy == "allowlist"
          issues << Issue.new(
            severity: Severity::Warning,
            message: "Slack DMs enabled with allowlist policy but allow_from is empty. " \
                     "Add Slack user IDs to allow_from array."
          )
        end
      end

      issues
    end

    # Check WhatsApp channel authentication
    private def self.check_whatsapp_auth(whatsapp : WhatsAppConfig) : Array(Issue)
      issues = [] of Issue
      return issues unless whatsapp.enabled?

      if whatsapp.allow_from.empty?
        issues << Issue.new(
          severity: Severity::Warning,
          message: "WhatsApp is enabled but allow_from is empty (denies all messages). " \
                   "Add phone numbers to allow_from array."
        )
      end

      issues
    end

    # Check gateway binding configuration
    private def self.check_gateway_binding(config : Config) : Array(Issue)
      issues = [] of Issue

      gateway = config.gateway
      return issues unless gateway

      if gateway.host == "0.0.0.0"
        issues << Issue.new(
          severity: Severity::Warning,
          message: "Gateway is bound to 0.0.0.0 (all network interfaces). " \
                   "This exposes the service to the network. " \
                   "Use '127.0.0.1' for localhost-only access."
        )
      end

      issues
    end
  end
end
