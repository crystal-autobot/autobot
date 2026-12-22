require "../../spec_helper"

private def empty_config
  Autobot::Config::Config.from_yaml("--- {}")
end

private def config_with_provider
  Autobot::Config::Config.from_yaml(<<-YAML
  providers:
    anthropic:
      api_key: "test-key"
  YAML
  )
end

describe Autobot::Config::Config do
  describe ".from_yaml" do
    it "creates config with nil sections from empty YAML" do
      config = empty_config
      config.agents.should be_nil
      config.channels.should be_nil
      config.providers.should be_nil
    end

    it "parses minimal YAML config" do
      config = config_with_provider
      config.providers.try(&.anthropic.try(&.api_key)).should eq("test-key")
    end

    it "parses Kimi configuration" do
      yaml = <<-YAML
      providers:
        kimi:
          api_key: "kimi-key"
      YAML

      config = Autobot::Config::Config.from_yaml(yaml)
      config.providers.try(&.kimi.try(&.api_key)).should eq("kimi-key")
    end

    it "parses channel configuration" do
      yaml = <<-YAML
      channels:
        telegram:
          enabled: true
          token: "bot-token"
          allow_from:
            - "user1"
            - "user2"
      YAML

      config = Autobot::Config::Config.from_yaml(yaml)
      tg = config.channels.try(&.telegram)
      tg.should_not be_nil
      tg.try(&.enabled?).should be_true
      tg.try(&.token).should eq("bot-token")
      tg.try(&.allow_from).should eq(["user1", "user2"])
    end

    it "parses custom commands with simple string format" do
      yaml = <<-YAML
      channels:
        telegram:
          enabled: true
          token: "token"
          custom_commands:
            macros:
              summarize: "Summarize the conversation"
            scripts:
              deploy: "/path/to/deploy.sh"
      YAML

      config = Autobot::Config::Config.from_yaml(yaml)
      cmds = config.channels.try(&.telegram.try(&.custom_commands))
      cmds.should_not be_nil
      cmds.try(&.macros["summarize"]?.try(&.value)).should eq("Summarize the conversation")
      cmds.try(&.macros["summarize"]?.try(&.description)).should be_nil
      cmds.try(&.scripts["deploy"]?.try(&.value)).should eq("/path/to/deploy.sh")
      cmds.try(&.scripts["deploy"]?.try(&.description)).should be_nil
    end

    it "parses custom commands with rich format including descriptions" do
      yaml = <<-YAML
      channels:
        telegram:
          enabled: true
          token: "token"
          custom_commands:
            macros:
              summarize:
                prompt: "Summarize the conversation"
                description: "Summarize chat in bullet points"
            scripts:
              deploy:
                path: "/path/to/deploy.sh"
                description: "Deploy to production"
      YAML

      config = Autobot::Config::Config.from_yaml(yaml)
      cmds = config.channels.try(&.telegram.try(&.custom_commands))
      cmds.should_not be_nil
      cmds.try(&.macros["summarize"]?.try(&.value)).should eq("Summarize the conversation")
      cmds.try(&.macros["summarize"]?.try(&.description)).should eq("Summarize chat in bullet points")
      cmds.try(&.scripts["deploy"]?.try(&.value)).should eq("/path/to/deploy.sh")
      cmds.try(&.scripts["deploy"]?.try(&.description)).should eq("Deploy to production")
    end

    it "parses custom commands with mixed formats" do
      yaml = <<-YAML
      channels:
        telegram:
          enabled: true
          token: "token"
          custom_commands:
            macros:
              summarize: "Summarize the conversation"
              translate:
                prompt: "Translate the following to English"
                description: "Translate text to English"
            scripts:
              deploy: "/path/to/deploy.sh"
              status:
                path: "/path/to/status.sh"
                description: "Check system status"
      YAML

      config = Autobot::Config::Config.from_yaml(yaml)
      cmds = config.channels.try(&.telegram.try(&.custom_commands))
      cmds.should_not be_nil

      cmds.try(&.macros["summarize"]?.try(&.value)).should eq("Summarize the conversation")
      cmds.try(&.macros["summarize"]?.try(&.description)).should be_nil
      cmds.try(&.macros["translate"]?.try(&.value)).should eq("Translate the following to English")
      cmds.try(&.macros["translate"]?.try(&.description)).should eq("Translate text to English")

      cmds.try(&.scripts["deploy"]?.try(&.value)).should eq("/path/to/deploy.sh")
      cmds.try(&.scripts["deploy"]?.try(&.description)).should be_nil
      cmds.try(&.scripts["status"]?.try(&.value)).should eq("/path/to/status.sh")
      cmds.try(&.scripts["status"]?.try(&.description)).should eq("Check system status")
    end

    it "parses agent defaults" do
      yaml = <<-YAML
      agents:
        defaults:
          model: "openai/gpt-4"
          max_tokens: 4096
          temperature: 0.5
      YAML

      config = Autobot::Config::Config.from_yaml(yaml)
      defaults = config.agents.try(&.defaults)
      defaults.should_not be_nil
      defaults.try(&.model).should eq("openai/gpt-4")
      defaults.try(&.max_tokens).should eq(4096)
      defaults.try(&.temperature).should eq(0.5)
    end

    it "parses tool settings" do
      yaml = <<-YAML
      tools:
        exec:
          timeout: 120
        sandbox: "bubblewrap"
      YAML

      config = Autobot::Config::Config.from_yaml(yaml)
      config.tools.try(&.exec.try(&.timeout)).should eq(120)
      config.tools.try(&.sandbox).should eq("bubblewrap")
    end

    it "parses the tool allowlist and filesystem roots" do
      yaml = <<-YAML
      tools:
        enabled: [read_file, "ha_*"]
        filesystem:
          roots: [notes, inbox]
      YAML

      config = Autobot::Config::Config.from_yaml(yaml)
      config.tools.try(&.enabled).should eq(["read_file", "ha_*"])
      config.tools.try(&.filesystem.try(&.roots)).should eq(["notes", "inbox"])
    end

    it "parses the web fetch domain allowlist" do
      config = Autobot::Config::Config.from_yaml("tools:\n  web:\n    allowed_domains: [example.com, \"*.strava.com\"]\n")
      config.tools.try(&.web.try(&.allowed_domains)).should eq(["example.com", "*.strava.com"])
      Autobot::Config::Config.from_yaml("tools:\n  web:\n    search:\n      api_key: x\n").tools.try(&.web.try(&.allowed_domains)).should eq([] of String)
    end

    it "parses the tools that end the turn" do
      config = Autobot::Config::Config.from_yaml("tools:\n  stop_after: [bash_notify]\n")
      config.tools.try(&.stop_after).should eq(["bash_notify"])
      Autobot::Config::Config.from_yaml("tools:\n  enabled: [read_file]\n").tools.try(&.stop_after).should eq([] of String)
    end

    it "parses telegram topics" do
      config = Autobot::Config::Config.from_yaml("channels:\n  telegram:\n    enabled: true\n    topics: [57, 58]\n")
      config.channels.try(&.telegram.try(&.topics)).should eq([57_i64, 58_i64])
      Autobot::Config::Config.from_yaml("channels:\n  telegram:\n    enabled: true\n").channels.try(&.telegram.try(&.topics)).should eq([] of Int64)
    end

    it "defaults transcription to enabled with no provider or key" do
      config = Autobot::Config::Config.from_yaml("{}")
      config.transcription.enabled?.should be_true
      config.transcription.provider.should be_nil
      config.transcription.own_key.should be_nil
    end

    it "parses the transcription section" do
      config = Autobot::Config::Config.from_yaml("transcription:\n  enabled: false\n  provider: groq\n  api_key: gsk\n")
      config.transcription.enabled?.should be_false
      config.transcription.provider.should eq("groq")
      config.transcription.own_key.should eq("gsk")
      config.transcription.provider_known?.should be_true
    end

    it "ignores an empty or unexpanded own key" do
      Autobot::Config::Config.from_yaml("transcription:\n  api_key: \"\"\n").transcription.own_key.should be_nil
      Autobot::Config::Config.from_yaml("transcription:\n  api_key: \"${WHISPER_KEY}\"\n").transcription.own_key.should be_nil
      Autobot::Config::Config.from_yaml("transcription:\n  provider: whisperx\n").transcription.provider_known?.should be_false
    end

    it "carries a transcription model through to the source" do
      config = Autobot::Config::Config.from_yaml("transcription:\n  provider: groq\n  model: whisper-large-v3\n  api_key: gsk\n")
      source = config.transcription_source.should_not be_nil
      source.provider.should eq("groq")
      source.model.should eq("whisper-large-v3")
    end

    it "leaves the transcription model unset by default" do
      Autobot::Config::Config.from_yaml("transcription:\n  api_key: gsk\n").transcription_source.try(&.model).should be_nil
    end

    it "defaults to all tools and the whole workspace" do
      config = Autobot::Config::Config.from_yaml("tools:\n  sandbox: none\n")
      config.tools.try(&.enabled).should eq([] of String)
      config.tools.try(&.filesystem).should be_nil
    end
  end

  describe "#filesystem_roots" do
    it "adds the inbox so engine-supplied paths stay readable" do
      config = Autobot::Config::Config.from_yaml("tools:\n  filesystem:\n    roots: [skills, vendor]\n")
      config.filesystem_roots.should eq(["skills", "vendor", "inbox"])
    end

    it "does not repeat an inbox that is already listed" do
      config = Autobot::Config::Config.from_yaml("tools:\n  filesystem:\n    roots: [inbox]\n")
      config.filesystem_roots.should eq(["inbox"])
    end

    it "honours a renamed inbox" do
      config = Autobot::Config::Config.from_yaml("media:\n  inbox: incoming\ntools:\n  filesystem:\n    roots: [notes]\n")
      config.filesystem_roots.should eq(["notes", "incoming"])
    end

    it "stays empty when no roots are configured, leaving the whole workspace open" do
      Autobot::Config::Config.from_yaml("{}").filesystem_roots.should be_empty
    end
  end

  describe "#workspace_path" do
    it "expands home directory with defaults" do
      config = empty_config
      path = config.workspace_path
      path.to_s.should_not contain("~")
      path.to_s.should contain("autobot")
    end

    it "resolves relative workspace against Loader.config_dir rather than cwd" do
      original_config_dir = Autobot::Config::Loader.config_dir
      Autobot::Config::Loader.config_dir = Path["/srv/bot"]

      config = empty_config
      config.workspace_path.should eq(Path["/srv/bot/workspace"])
    ensure
      Autobot::Config::Loader.config_dir = original_config_dir if original_config_dir
    end
  end

  describe "#cron_store_path" do
    it "resolves default and custom cron.store_path against Loader.config_dir" do
      original_config_dir = Autobot::Config::Loader.config_dir
      Autobot::Config::Loader.config_dir = Path["/srv/bot"]

      empty_config.cron_store_path.should eq(Path["/srv/bot/cron.json"])

      custom = Autobot::Config::Config.from_yaml("cron:\n  store_path: data/jobs.json\n")
      custom.cron_store_path.should eq(Path["/srv/bot/data/jobs.json"])
    ensure
      Autobot::Config::Loader.config_dir = original_config_dir if original_config_dir
    end
  end

  describe "#transcription_source" do
    it "prefers groq over openai when both chat providers have keys" do
      source = Autobot::Config::Config.from_yaml("providers:\n  groq:\n    api_key: gsk\n  openai:\n    api_key: sk\n").transcription_source
      source.should eq(Autobot::Config::TranscriptionConfig::Source.new("groq", "gsk", own_key: false))
    end

    it "is nil when no chat provider can transcribe or the key is unexpanded" do
      Autobot::Config::Config.from_yaml("providers:\n  anthropic:\n    api_key: ant\n").transcription_source.should be_nil
      Autobot::Config::Config.from_yaml("providers:\n  groq:\n    api_key: \"${GROQ_API_KEY}\"\n").transcription_source.should be_nil
      Autobot::Config::Config.from_yaml("{}").transcription_source.should be_nil
    end

    it "is nil when transcription is disabled" do
      Autobot::Config::Config.from_yaml("transcription:\n  enabled: false\nproviders:\n  groq:\n    api_key: gsk\n").transcription_source.should be_nil
    end

    it "uses only the pinned provider's chat key" do
      both = "providers:\n  groq:\n    api_key: gsk\n  openai:\n    api_key: sk\n"
      source = Autobot::Config::Config.from_yaml("transcription:\n  provider: openai\n" + both).transcription_source
      source.should eq(Autobot::Config::TranscriptionConfig::Source.new("openai", "sk", own_key: false))
      Autobot::Config::Config.from_yaml("transcription:\n  provider: openai\nproviders:\n  groq:\n    api_key: gsk\n").transcription_source.should be_nil
    end

    it "uses its own key ahead of the chat providers, on openai unless pinned" do
      source = Autobot::Config::Config.from_yaml("transcription:\n  api_key: own\nproviders:\n  groq:\n    api_key: gsk\n").transcription_source
      source.should eq(Autobot::Config::TranscriptionConfig::Source.new("openai", "own", own_key: true))
      pinned = Autobot::Config::Config.from_yaml("transcription:\n  provider: groq\n  api_key: own\n").transcription_source
      pinned.should eq(Autobot::Config::TranscriptionConfig::Source.new("groq", "own", own_key: true))
    end
  end

  describe "#inbox_path" do
    it "defaults to inbox under the workspace" do
      config = Autobot::Config::Config.from_yaml("agents:\n  defaults:\n    workspace: /srv/bot/workspace\n")
      config.inbox_path.should eq(Path["/srv/bot/workspace/inbox"])
    end

    it "resolves a relative media.inbox against the workspace" do
      yaml = <<-YAML
      agents:
        defaults:
          workspace: /srv/bot/workspace
      media:
        inbox: incoming/files
      YAML

      Autobot::Config::Config.from_yaml(yaml).inbox_path.should eq(Path["/srv/bot/workspace/incoming/files"])
    end

    it "keeps an absolute media.inbox" do
      yaml = <<-YAML
      media:
        inbox: /srv/shared/inbox
      YAML

      Autobot::Config::Config.from_yaml(yaml).inbox_path.should eq(Path["/srv/shared/inbox"])
    end
  end

  describe "#default_model" do
    it "returns default when no agents configured" do
      config = empty_config
      config.default_model.should eq("anthropic/claude-sonnet-4-5")
    end

    it "returns configured model" do
      yaml = <<-YAML
      agents:
        defaults:
          model: "openai/gpt-4"
      YAML

      config = Autobot::Config::Config.from_yaml(yaml)
      config.default_model.should eq("openai/gpt-4")
    end
  end

  describe "#match_provider" do
    it "returns nil when no providers configured" do
      config = empty_config
      provider_config, provider_name = config.match_provider("anthropic/claude")
      provider_config.should be_nil
      provider_name.should be_nil
    end

    it "matches provider by model name" do
      yaml = <<-YAML
      providers:
        anthropic:
          api_key: "ant-key"
        openai:
          api_key: "oai-key"
      YAML

      config = Autobot::Config::Config.from_yaml(yaml)
      provider_config, provider_name = config.match_provider("anthropic/claude-3")
      provider_config.should_not be_nil
      provider_name.should eq("anthropic")
    end

    it "matches Kimi provider by model name" do
      yaml = <<-YAML
      providers:
        kimi:
          api_key: "kimi-key"
      YAML

      config = Autobot::Config::Config.from_yaml(yaml)
      provider_config, provider_name = config.match_provider("kimi/kimi-for-coding")
      provider_config.should_not be_nil
      provider_name.should eq("kimi")
    end

    it "falls back to first provider with API key" do
      config = config_with_provider
      provider_config, provider_name = config.match_provider("unknown-model")
      provider_config.should_not be_nil
      provider_name.should eq("anthropic")
    end

    it "returns nil for bedrock models" do
      yaml = <<-YAML
      providers:
        anthropic:
          api_key: "ant-key"
      YAML

      config = Autobot::Config::Config.from_yaml(yaml)
      provider_config, provider_name = config.match_provider("bedrock/anthropic.claude-3")
      provider_config.should be_nil
      provider_name.should be_nil
    end
  end

  describe "#match_bedrock" do
    it "returns nil when no bedrock configured" do
      config = empty_config
      config.match_bedrock.should be_nil
    end

    it "returns nil for non-bedrock model" do
      yaml = <<-YAML
      providers:
        bedrock:
          access_key_id: "AKIAIOSFODNN7EXAMPLE"
          secret_access_key: "secret"
      YAML

      config = Autobot::Config::Config.from_yaml(yaml)
      config.match_bedrock("anthropic/claude-3").should be_nil
    end

    it "returns config for bedrock model with prefix" do
      yaml = <<-YAML
      agents:
        defaults:
          model: "bedrock/anthropic.claude-3-5-sonnet-20241022-v2:0"
      providers:
        bedrock:
          access_key_id: "AKIAIOSFODNN7EXAMPLE"
          secret_access_key: "secret"
          region: "eu-west-1"
      YAML

      config = Autobot::Config::Config.from_yaml(yaml)
      bedrock = config.match_bedrock
      bedrock.should_not be_nil
      bedrock.try(&.region).should eq("eu-west-1")
    end

    it "returns nil when bedrock credentials are empty" do
      yaml = <<-YAML
      agents:
        defaults:
          model: "bedrock/anthropic.claude-3"
      providers:
        bedrock:
          access_key_id: ""
          secret_access_key: ""
      YAML

      config = Autobot::Config::Config.from_yaml(yaml)
      config.match_bedrock.should be_nil
    end
  end

  describe "#provider_by_name" do
    it "returns nil when no providers configured" do
      config = empty_config
      config.provider_by_name("openai").should be_nil
    end

    it "finds provider by name" do
      yaml = <<-YAML
      providers:
        openai:
          api_key: "oai-key"
      YAML

      config = Autobot::Config::Config.from_yaml(yaml)
      provider = config.provider_by_name("openai")
      provider.should_not be_nil
      provider.try(&.api_key).should eq("oai-key")
    end

    it "is case-insensitive" do
      yaml = <<-YAML
      providers:
        gemini:
          api_key: "gem-key"
      YAML

      config = Autobot::Config::Config.from_yaml(yaml)
      config.provider_by_name("Gemini").should_not be_nil
      config.provider_by_name("GEMINI").should_not be_nil
    end

    it "returns nil for provider with empty api_key" do
      yaml = <<-YAML
      providers:
        openai:
          api_key: ""
      YAML

      config = Autobot::Config::Config.from_yaml(yaml)
      config.provider_by_name("openai").should be_nil
    end

    it "returns nil for unknown provider name" do
      config = config_with_provider
      config.provider_by_name("unknown").should be_nil
    end
  end

  describe "#validate!" do
    it "raises when no provider has API key" do
      config = empty_config
      expect_raises(Exception, /No LLM provider configured/) do
        config.validate!
      end
    end

    it "passes when a provider has API key" do
      config = config_with_provider
      config.validate! # should not raise
    end

    it "passes when only bedrock is configured" do
      yaml = <<-YAML
      providers:
        bedrock:
          access_key_id: "AKIAIOSFODNN7EXAMPLE"
          secret_access_key: "secret"
      YAML

      config = Autobot::Config::Config.from_yaml(yaml)
      config.validate! # should not raise
    end
  end
end

describe Autobot::Config::AgentDefaults do
  it "has sensible default values" do
    defaults = Autobot::Config::AgentDefaults.from_yaml("--- {}")
    defaults.model.should eq("anthropic/claude-sonnet-4-5")
    defaults.max_tokens.should eq(8192)
    defaults.temperature.should eq(0.7)
    defaults.max_tool_iterations.should eq(20)
    defaults.memory_window.should eq(50)
  end
end

describe Autobot::Config::TelegramConfig do
  it "is disabled by default" do
    tg = Autobot::Config::TelegramConfig.from_yaml("--- {}")
    tg.enabled?.should be_false
    tg.token.should eq("")
    tg.allow_from.should be_empty
  end
end

describe Autobot::Config::CustomCommandEntry do
  it "parses from a simple string" do
    entry = Autobot::Config::CustomCommandEntry.from_yaml(%("hello world"))
    entry.value.should eq("hello world")
    entry.description.should be_nil
  end

  it "parses from a mapping with prompt key" do
    yaml = <<-YAML
    prompt: "Summarize the conversation"
    description: "Summarize chat"
    YAML

    entry = Autobot::Config::CustomCommandEntry.from_yaml(yaml)
    entry.value.should eq("Summarize the conversation")
    entry.description.should eq("Summarize chat")
  end

  it "parses from a mapping with path key" do
    yaml = <<-YAML
    path: "/path/to/script.sh"
    description: "Run a script"
    YAML

    entry = Autobot::Config::CustomCommandEntry.from_yaml(yaml)
    entry.value.should eq("/path/to/script.sh")
    entry.description.should eq("Run a script")
  end

  it "parses from a mapping without description" do
    yaml = <<-YAML
    prompt: "Do something"
    YAML

    entry = Autobot::Config::CustomCommandEntry.from_yaml(yaml)
    entry.value.should eq("Do something")
    entry.description.should be_nil
  end
end

describe Autobot::Config::CustomCommandsConfig do
  it "has empty defaults" do
    config = Autobot::Config::CustomCommandsConfig.from_yaml("--- {}")
    config.macros.should be_empty
    config.scripts.should be_empty
  end
end

describe Autobot::Config::ImageConfig do
  it "has correct defaults" do
    config = Autobot::Config::ImageConfig.from_yaml("--- {}")
    config.enabled?.should be_true
    config.provider.should be_nil
    config.model.should be_nil
    config.size.should eq("1024x1024")
  end

  it "parses all fields" do
    yaml = <<-YAML
    enabled: false
    provider: openai
    model: gpt-image-1
    size: 512x512
    YAML

    config = Autobot::Config::ImageConfig.from_yaml(yaml)
    config.enabled?.should be_false
    config.provider.should eq("openai")
    config.model.should eq("gpt-image-1")
    config.size.should eq("512x512")
  end
end

describe Autobot::Config::ToolsConfig do
  it "parses image config" do
    yaml = <<-YAML
    image:
      enabled: true
      provider: gemini
    YAML

    config = Autobot::Config::ToolsConfig.from_yaml(yaml)
    config.image.should_not be_nil
    config.image.try(&.provider).should eq("gemini")
  end

  it "has nil image config by default" do
    config = Autobot::Config::ToolsConfig.from_yaml("--- {}")
    config.image.should be_nil
  end
end

describe Autobot::Config::PluginConfig do
  it "is enabled by default" do
    config = Autobot::Config::PluginConfig.from_yaml("--- {}")
    config.enabled?.should be_true
  end

  it "can be disabled" do
    config = Autobot::Config::PluginConfig.from_yaml("enabled: false")
    config.enabled?.should be_false
  end
end

describe Autobot::Config::PluginsConfig do
  it "has nil plugin configs by default" do
    config = Autobot::Config::PluginsConfig.from_yaml("--- {}")
    config.sqlite.should be_nil
    config.github.should be_nil
    config.weather.should be_nil
  end

  it "parses plugin enabled/disabled states" do
    yaml = <<-YAML
    sqlite:
      enabled: true
    github:
      enabled: false
    YAML

    config = Autobot::Config::PluginsConfig.from_yaml(yaml)
    config.sqlite.try(&.enabled?).should be_true
    config.github.try(&.enabled?).should be_false
    config.weather.should be_nil
  end

  describe "#enabled?" do
    it "returns true for unconfigured plugins (default enabled)" do
      config = Autobot::Config::PluginsConfig.from_yaml("--- {}")
      config.enabled?("sqlite").should be_true
      config.enabled?("github").should be_true
      config.enabled?("weather").should be_true
    end

    it "returns false for explicitly disabled plugins" do
      config = Autobot::Config::PluginsConfig.from_yaml("sqlite:\n  enabled: false")
      config.enabled?("sqlite").should be_false
    end

    it "returns true for explicitly enabled plugins" do
      config = Autobot::Config::PluginsConfig.from_yaml("sqlite:\n  enabled: true")
      config.enabled?("sqlite").should be_true
    end

    it "returns true for unknown plugin names" do
      config = Autobot::Config::PluginsConfig.from_yaml("--- {}")
      config.enabled?("unknown").should be_true
    end
  end
end

describe "Config plugins integration" do
  it "parses plugins section from full config" do
    yaml = <<-YAML
    plugins:
      sqlite:
        enabled: true
      github:
        enabled: false
    YAML

    config = Autobot::Config::Config.from_yaml(yaml)
    plugins = config.plugins
    plugins.should_not be_nil
    plugins.try(&.enabled?("sqlite")).should be_true
    plugins.try(&.enabled?("github")).should be_false
    plugins.try(&.enabled?("weather")).should be_true
  end

  it "has nil plugins section by default" do
    config = Autobot::Config::Config.from_yaml("--- {}")
    config.plugins.should be_nil
  end
end

describe Autobot::Config::ProviderConfig do
  it "has empty API key by default" do
    pc = Autobot::Config::ProviderConfig.from_yaml("--- {}")
    pc.api_key.should eq("")
    pc.api_base?.should be_nil
    pc.thinking.should be_nil
  end

  it "parses nested thinking level and budget" do
    by_level = Autobot::Config::ProviderConfig.from_yaml("api_key: test\nthinking:\n  level: low\n")
    by_level.thinking.try(&.level).should eq("low")
    by_level.thinking.try(&.budget).should be_nil

    by_budget = Autobot::Config::ProviderConfig.from_yaml("api_key: test\nthinking:\n  budget: 4096\n")
    by_budget.thinking.try(&.level).should be_nil
    by_budget.thinking.try(&.budget).should eq(4096)
  end
end

describe Autobot::Config::BedrockProviderConfig do
  it "has empty defaults" do
    cfg = Autobot::Config::BedrockProviderConfig.from_yaml("--- {}")
    cfg.access_key_id.should eq("")
    cfg.secret_access_key.should eq("")
    cfg.region.should eq("us-east-1")
    cfg.configured?.should be_false
  end

  it "is configured when credentials are present" do
    yaml = <<-YAML
    access_key_id: "AKIAIOSFODNN7EXAMPLE"
    secret_access_key: "secret"
    YAML

    cfg = Autobot::Config::BedrockProviderConfig.from_yaml(yaml)
    cfg.configured?.should be_true
  end

  it "is not configured when access_key_id is empty" do
    yaml = <<-YAML
    access_key_id: ""
    secret_access_key: "secret"
    YAML

    cfg = Autobot::Config::BedrockProviderConfig.from_yaml(yaml)
    cfg.configured?.should be_false
  end

  it "parses optional guardrail settings" do
    yaml = <<-YAML
    access_key_id: "AKIAIOSFODNN7EXAMPLE"
    secret_access_key: "secret"
    guardrail_id: "gr-123"
    guardrail_version: "1"
    YAML

    cfg = Autobot::Config::BedrockProviderConfig.from_yaml(yaml)
    cfg.guardrail_id.should eq("gr-123")
    cfg.guardrail_version.should eq("1")
  end
end

describe Autobot::Config::CronConfig do
  it "has correct defaults" do
    config = Autobot::Config::CronConfig.from_yaml("--- {}")
    config.enabled?.should be_true
    config.store_path.should eq("./cron.json")
    config.exec_timeout.should eq(30)
  end

  it "parses custom exec_timeout" do
    config = Autobot::Config::CronConfig.from_yaml("exec_timeout: 60")
    config.exec_timeout.should eq(60)
  end
end

describe Autobot::Config::RateLimitConfig do
  it "parses global, session, and per_tool limits with default window_seconds" do
    cfg = Autobot::Config::RateLimitConfig.from_yaml(<<-YAML
    global:
      max_calls: 200
    session:
      max_calls: 50
      window_seconds: 30
    per_tool:
      exec:
        max_calls: 15
    YAML
    )
    cfg.global.try(&.max_calls).should eq(200)
    cfg.global.try(&.window_seconds).should eq(60)
    cfg.session.try(&.max_calls).should eq(50)
    cfg.session.try(&.window_seconds).should eq(30)
    cfg.per_tool.try(&.["exec"].max_calls).should eq(15)
  end

  it "leaves session nil when omitted" do
    cfg = Autobot::Config::RateLimitConfig.from_yaml("--- {}")
    cfg.session.should be_nil
  end
end
