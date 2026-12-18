require "../../spec_helper"
require "file_utils"

module ValidatorSpecHelpers
  # Helper to create a temporary config file
  def self.with_temp_config(content : String, &)
    Dir.mkdir_p("spec/tmp")
    path = Path["spec/tmp/test_config_#{Random.rand(10000)}.yml"]

    begin
      File.write(path, content)
      File.chmod(path, 0o600)
      yield path
    ensure
      File.delete(path) if File.exists?(path)
    end
  end

  # Helper to create a temporary .env file
  def self.with_temp_env(config_path : Path, content : String? = nil, &)
    env_path = config_path.parent / ".env"

    begin
      if content
        File.write(env_path, content)
        File.chmod(env_path, 0o600)
      end
      yield env_path
    ensure
      File.delete(env_path) if File.exists?(env_path)
    end
  end
end

describe Autobot::Config::Validator do
  describe ".validate" do
    it "returns minimal issues for valid configuration with env reference" do
      config_yaml = <<-YAML
      providers:
        anthropic:
          api_key: "${ANTHROPIC_API_KEY}"
      tools:
        sandbox: "auto"
      YAML

      Autobot::Tools::Sandbox.detect_override = Autobot::Tools::Sandbox::Type::Bubblewrap
      ValidatorSpecHelpers.with_temp_config(config_yaml) do |path|
        ValidatorSpecHelpers.with_temp_env(path, "ANTHROPIC_API_KEY=test") do
          # Set ENV for validation
          ENV["ANTHROPIC_API_KEY"] = "sk-test123456789012345678"

          config = Autobot::Config::Config.from_yaml(config_yaml)
          issues = Autobot::Config::Validator.validate(config, path)

          # With env reference and no plaintext secrets, only error should be
          # that provider is not configured (since validation checks the YAML content)
          errors = issues.select { |i| i.severity == Autobot::Config::Validator::Severity::Error }
          # No plaintext secrets, but provider not configured check might fail
          errors.size.should be <= 1
        end
      end
    ensure
      Autobot::Tools::Sandbox.detect_override = nil
    end

    it "detects plaintext secrets in config" do
      config_yaml = <<-YAML
      providers:
        anthropic:
          api_key: "sk-ant-plaintext-secret-here"
      YAML

      ValidatorSpecHelpers.with_temp_config(config_yaml) do |path|
        config = Autobot::Config::Config.from_yaml(config_yaml)
        issues = Autobot::Config::Validator.validate(config, path)

        errors = issues.select { |i| i.severity == Autobot::Config::Validator::Severity::Error }
        errors.size.should be > 0
        errors.any?(&.message.includes?("Plaintext secrets")).should be_true
      end
    end

    it "warns about missing .env file" do
      config_yaml = <<-YAML
      providers:
        anthropic:
          api_key: "${ANTHROPIC_API_KEY}"
      YAML

      ValidatorSpecHelpers.with_temp_config(config_yaml) do |path|
        config = Autobot::Config::Config.from_yaml(config_yaml)
        issues = Autobot::Config::Validator.validate(config, path)

        warnings = issues.select { |i| i.severity == Autobot::Config::Validator::Severity::Warning }
        warnings.any?(&.message.includes?(".env file not found")).should be_true
      end
    end

    it "detects insecure .env permissions" do
      config_yaml = <<-YAML
      providers:
        anthropic:
          api_key: "${ANTHROPIC_API_KEY}"
      YAML

      ValidatorSpecHelpers.with_temp_config(config_yaml) do |path|
        ValidatorSpecHelpers.with_temp_env(path, "ANTHROPIC_API_KEY=test") do |env_path|
          File.chmod(env_path, 0o644) # Insecure permissions

          config = Autobot::Config::Config.from_yaml(config_yaml)
          issues = Autobot::Config::Validator.validate(config, path)

          errors = issues.select { |i| i.severity == Autobot::Config::Validator::Severity::Error }
          errors.any?(&.message.includes?("insecure permissions")).should be_true
        end
      end
    end

    it "detects missing provider configuration" do
      config_yaml = <<-YAML
      providers:
        anthropic:
          api_key: "${ANTHROPIC_API_KEY}"
      YAML

      ValidatorSpecHelpers.with_temp_config(config_yaml) do |path|
        config = Autobot::Config::Config.from_yaml(config_yaml)
        issues = Autobot::Config::Validator.validate(config, path)

        errors = issues.select { |i| i.severity == Autobot::Config::Validator::Severity::Error }
        errors.any?(&.message.includes?("No LLM provider")).should be_true
      end
    end

    it "does not report missing provider when bedrock is configured" do
      config_yaml = <<-YAML
      providers:
        bedrock:
          access_key_id: "AKIAIOSFODNN7EXAMPLE"
          secret_access_key: "secret"
      YAML

      Autobot::Tools::Sandbox.detect_override = Autobot::Tools::Sandbox::Type::Bubblewrap
      ValidatorSpecHelpers.with_temp_config(config_yaml) do |path|
        ValidatorSpecHelpers.with_temp_env(path, "AWS_ACCESS_KEY_ID=test") do
          config = Autobot::Config::Config.from_yaml(config_yaml)
          issues = Autobot::Config::Validator.validate(config, path)

          errors = issues.select { |i| i.severity == Autobot::Config::Validator::Severity::Error }
          errors.any?(&.message.includes?("No LLM provider")).should be_false
        end
      end
    ensure
      Autobot::Tools::Sandbox.detect_override = nil
    end

    it "names the configured backend when it is not installed" do
      config_yaml = <<-YAML
      tools:
        sandbox: "docker"
      YAML

      Autobot::Tools::Sandbox.detect_override = Autobot::Tools::Sandbox::Type::Bubblewrap
      ValidatorSpecHelpers.with_temp_config(config_yaml) do |path|
        config = Autobot::Config::Config.from_yaml(config_yaml)
        issues = Autobot::Config::Validator.validate(config, path)

        issues.map(&.message).any?(&.includes?("docker is configured but not installed")).should be_true
      end
    ensure
      Autobot::Tools::Sandbox.detect_override = nil
    end

    it "detects gateway bound to all interfaces" do
      config_yaml = <<-YAML
      providers:
        anthropic:
          api_key: "${ANTHROPIC_API_KEY}"
      gateway:
        host: "0.0.0.0"
      YAML

      ValidatorSpecHelpers.with_temp_config(config_yaml) do |path|
        config = Autobot::Config::Config.from_yaml(config_yaml)
        issues = Autobot::Config::Validator.validate(config, path)

        warnings = issues.select { |i| i.severity == Autobot::Config::Validator::Severity::Warning }
        warnings.any?(&.message.includes?("0.0.0.0")).should be_true
      end
    end
  end

  describe ".format_issues" do
    it "returns success message when no issues" do
      issues = [] of Autobot::Config::ValidatorCommon::Issue
      output = Autobot::Config::Validator.format_issues(issues)
      output.should eq("✓ All checks passed!")
    end

    it "formats errors, warnings, and info" do
      issues = [
        Autobot::Config::ValidatorCommon::Issue.new(
          severity: Autobot::Config::ValidatorCommon::Severity::Error,
          message: "Critical error"
        ),
        Autobot::Config::ValidatorCommon::Issue.new(
          severity: Autobot::Config::ValidatorCommon::Severity::Warning,
          message: "Warning message"
        ),
        Autobot::Config::ValidatorCommon::Issue.new(
          severity: Autobot::Config::ValidatorCommon::Severity::Info,
          message: "Info message"
        ),
      ]

      output = Autobot::Config::Validator.format_issues(issues)
      output.should contain("❌ ERRORS")
      output.should contain("⚠️  WARNINGS")
      output.should contain("ℹ️  INFO")
      output.should contain("Critical error")
      output.should contain("Warning message")
      output.should contain("Info message")
      output.should contain("Summary: 1 errors, 1 warnings, 1 info")
    end
  end

  describe ".has_errors?" do
    it "returns true when issues contain errors" do
      issues = [
        Autobot::Config::ValidatorCommon::Issue.new(
          severity: Autobot::Config::ValidatorCommon::Severity::Error,
          message: "Error"
        ),
      ]
      Autobot::Config::Validator.has_errors?(issues).should be_true
    end

    it "returns false when issues contain no errors" do
      issues = [
        Autobot::Config::ValidatorCommon::Issue.new(
          severity: Autobot::Config::ValidatorCommon::Severity::Warning,
          message: "Warning"
        ),
      ]
      Autobot::Config::Validator.has_errors?(issues).should be_false
    end
  end

  describe ".has_warnings?" do
    it "returns true when issues contain warnings" do
      issues = [
        Autobot::Config::ValidatorCommon::Issue.new(
          severity: Autobot::Config::ValidatorCommon::Severity::Warning,
          message: "Warning"
        ),
      ]
      Autobot::Config::Validator.has_warnings?(issues).should be_true
    end

    it "returns false when issues contain no warnings" do
      issues = [
        Autobot::Config::ValidatorCommon::Issue.new(
          severity: Autobot::Config::ValidatorCommon::Severity::Error,
          message: "Error"
        ),
      ]
      Autobot::Config::Validator.has_warnings?(issues).should be_false
    end
  end
end

describe Autobot::Config::ConfigValidator do
  describe "provider validation" do
    it "accepts every supported provider configured on its own" do
      %w[anthropic openai openrouter deepseek groq gemini kimi vllm duckai].each do |provider|
        config = Autobot::Config::Config.from_yaml(<<-YAML
        providers:
          #{provider}:
            api_key: "test-key"
        YAML
        )
        Autobot::Config::ConfigValidator.validate(config).should be_empty
      end

      gemini_oauth = Autobot::Config::Config.from_yaml(<<-YAML
      providers:
        gemini:
          refresh_token: "oauth-refresh-token"
      YAML
      )
      Autobot::Config::ConfigValidator.validate(gemini_oauth).should be_empty

      bedrock = Autobot::Config::Config.from_yaml(<<-YAML
      providers:
        bedrock:
          access_key_id: "AKIAIOSFODNN7EXAMPLE"
          secret_access_key: "secret"
      YAML
      )
      Autobot::Config::ConfigValidator.validate(bedrock).should be_empty
    end

    it "rejects unexpanded env placeholder for kimi" do
      config = Autobot::Config::Config.from_yaml(<<-YAML
      providers:
        kimi:
          api_key: "${KIMI_API_KEY}"
      YAML
      )
      issues = Autobot::Config::ConfigValidator.validate(config)

      errors = issues.select { |i| i.severity == Autobot::Config::ValidatorCommon::Severity::Error }
      errors.any?(&.message.includes?("No LLM provider configured")).should be_true
    end
  end

  describe "transcription validation" do
    it "rejects an unknown transcription provider" do
      config = Autobot::Config::Config.from_yaml("transcription:\n  provider: whisperx\n")
      issues = Autobot::Config::ConfigValidator.validate(config)

      errors = issues.select { |i| i.severity == Autobot::Config::ValidatorCommon::Severity::Error }
      errors.any?(&.message.includes?("Unknown transcription provider 'whisperx'")).should be_true
    end

    it "accepts a known transcription provider" do
      config = Autobot::Config::Config.from_yaml("transcription:\n  provider: groq\n")
      issues = Autobot::Config::ConfigValidator.validate(config)

      issues.any?(&.message.includes?("transcription provider")).should be_false
    end
  end

  describe "thinking validation" do
    it "accepts valid Gemini thinking level or budget" do
      %w[minimal Low medium high XHigh].each do |level|
        level_cfg = Autobot::Config::Config.from_yaml(<<-YAML
        providers:
          gemini:
            api_key: "test-key"
            thinking:
              level: "#{level}"
        YAML
        )
        Autobot::Config::ConfigValidator.validate(level_cfg).should be_empty
      end

      [-1, 0, 4096].each do |budget|
        budget_cfg = Autobot::Config::Config.from_yaml(<<-YAML
        providers:
          gemini:
            api_key: "test-key"
            thinking:
              budget: #{budget}
        YAML
        )
        Autobot::Config::ConfigValidator.validate(budget_cfg).should be_empty
      end
    end

    it "rejects setting both level and budget under providers.gemini.thinking" do
      config = Autobot::Config::Config.from_yaml(<<-YAML
      providers:
        gemini:
          api_key: "test-key"
          thinking:
            level: "low"
            budget: 1024
      YAML
      )
      issues = Autobot::Config::ConfigValidator.validate(config)

      errors = issues.select { |i| i.severity == Autobot::Config::ValidatorCommon::Severity::Error }
      errors.any?(&.message.includes?("cannot set both 'level' and 'budget'")).should be_true
    end

    it "rejects an unknown Gemini thinking level" do
      config = Autobot::Config::Config.from_yaml(<<-YAML
      providers:
        gemini:
          api_key: "test-key"
          thinking:
            level: "turbo"
      YAML
      )
      issues = Autobot::Config::ConfigValidator.validate(config)

      errors = issues.select { |i| i.severity == Autobot::Config::ValidatorCommon::Severity::Error }
      errors.any?(&.message.includes?("Unknown Gemini thinking level 'turbo'")).should be_true
    end

    it "rejects a Gemini thinking budget below -1" do
      config = Autobot::Config::Config.from_yaml(<<-YAML
      providers:
        gemini:
          api_key: "test-key"
          thinking:
            budget: -2
      YAML
      )
      issues = Autobot::Config::ConfigValidator.validate(config)

      errors = issues.select { |i| i.severity == Autobot::Config::ValidatorCommon::Severity::Error }
      errors.any?(&.message.includes?("Invalid Gemini thinking budget '-2'")).should be_true
    end

    it "warns when thinking is configured on a non-Gemini provider" do
      config = Autobot::Config::Config.from_yaml(<<-YAML
      providers:
        openai:
          api_key: "test-key"
          thinking:
            level: "low"
      YAML
      )
      issues = Autobot::Config::ConfigValidator.validate(config)

      warnings = issues.select { |i| i.severity == Autobot::Config::ValidatorCommon::Severity::Warning }
      warnings.any?(&.message.includes?("providers.openai.thinking is only supported for gemini")).should be_true
    end
  end

  describe "rate limit validation" do
    it "accepts positive rate limit values for global, session, and per_tool" do
      config = Autobot::Config::Config.from_yaml(<<-YAML
      providers:
        anthropic:
          api_key: "test-key"
      tools:
        rate_limit:
          global:
            max_calls: 100
            window_seconds: 60
          session:
            max_calls: 50
            window_seconds: 60
          per_tool:
            exec:
              max_calls: 10
              window_seconds: 30
      YAML
      )
      Autobot::Config::ConfigValidator.validate(config).should be_empty
    end

    it "rejects non-positive max_calls or window_seconds across global, session, and per_tool" do
      config = Autobot::Config::Config.from_yaml(<<-YAML
      providers:
        anthropic:
          api_key: "test-key"
      tools:
        rate_limit:
          global:
            max_calls: 0
            window_seconds: 60
          session:
            max_calls: 10
            window_seconds: 0
          per_tool:
            exec:
              max_calls: -1
              window_seconds: -5
      YAML
      )
      issues = Autobot::Config::ConfigValidator.validate(config)
      errors = issues.select { |issue| issue.severity == Autobot::Config::ValidatorCommon::Severity::Error }

      errors.any?(&.message.includes?("tools.rate_limit.global.max_calls")).should be_true
      errors.any?(&.message.includes?("tools.rate_limit.session.window_seconds")).should be_true
      errors.any?(&.message.includes?("tools.rate_limit.per_tool.exec.max_calls")).should be_true
      errors.any?(&.message.includes?("tools.rate_limit.per_tool.exec.window_seconds")).should be_true
    end
  end

  describe "channel validation" do
    it "detects Telegram with empty allow_from" do
      config_yaml = <<-YAML
      providers:
        anthropic:
          api_key: "test-key"
      channels:
        telegram:
          enabled: true
          token: "123:ABC"
          allow_from: []
      YAML

      config = Autobot::Config::Config.from_yaml(config_yaml)
      issues = Autobot::Config::ConfigValidator.validate(config)

      warnings = issues.select { |i| i.severity == Autobot::Config::ValidatorCommon::Severity::Warning }
      warnings.any?(&.message.includes?("allow_from is empty")).should be_true
    end

    it "detects missing Slack token" do
      config_yaml = <<-YAML
      providers:
        anthropic:
          api_key: "test-key"
      channels:
        slack:
          enabled: true
          bot_token: "${SLACK_BOT_TOKEN}"
      YAML

      config = Autobot::Config::Config.from_yaml(config_yaml)
      issues = Autobot::Config::ConfigValidator.validate(config)

      warnings = issues.select { |i| i.severity == Autobot::Config::ValidatorCommon::Severity::Warning }
      warnings.any?(&.message.includes?("bot_token is not set")).should be_true
    end
  end
end

describe Autobot::Config::Env do
  describe ".file?" do
    it "detects .env file" do
      Autobot::Config::Env.file?(".env").should be_true
    end

    it "detects .env.* files" do
      Autobot::Config::Env.file?(".env.local").should be_true
      Autobot::Config::Env.file?(".env.production").should be_true
      Autobot::Config::Env.file?(".env.development").should be_true
    end

    it "detects *.env files" do
      Autobot::Config::Env.file?("secrets.env").should be_true
      Autobot::Config::Env.file?("config.env").should be_true
    end

    it "does not detect regular files" do
      Autobot::Config::Env.file?("config.yml").should be_false
      Autobot::Config::Env.file?("environment.rb").should be_false
    end
  end

  describe ".command_references_file?" do
    it "detects .env references in commands" do
      Autobot::Config::Env.command_references_file?("cat .env").should be_true
      Autobot::Config::Env.command_references_file?("cp .env.local .env").should be_true
      Autobot::Config::Env.command_references_file?("rm secrets.env").should be_true
    end

    it "does not detect false positives" do
      Autobot::Config::Env.command_references_file?("echo 'test'").should be_false
      Autobot::Config::Env.command_references_file?("ls -la").should be_false
    end
  end
end
