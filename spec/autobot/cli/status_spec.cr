require "../../spec_helper"

describe Autobot::CLI::Status do
  it "reports kimi, bedrock, OAuth gemini, and unexpanded placeholders via configured?" do
    tmp = TestHelper.tmp_dir
    previous_config_dir = Autobot::Config::Loader.config_dir
    config_file = tmp / "config.yml"
    File.write(config_file, <<-YAML
    providers:
      anthropic:
        api_key: "${UNSET_STATUS_SPEC_ANTHROPIC_KEY}"
      gemini:
        refresh_token: "oauth-refresh-token"
      kimi:
        api_key: "test-kimi-key"
      bedrock:
        access_key_id: "AKIAIOSFODNN7EXAMPLE"
        secret_access_key: "secret"
    plugins:
      sqlite:
        enabled: false
      github:
        enabled: false
      weather:
        enabled: false
    YAML
    )

    io = IO::Memory.new
    Autobot::CLI::Status.run(config_file.to_s, io)
    output = io.to_s

    output.should contain("  anthropic: not set\n")
    output.should contain("  gemini: ✓ configured\n")
    output.should contain("  kimi: ✓ configured\n")
    output.should contain("  bedrock: ✓ configured\n")
    output.should contain("  openai: not set\n")
  ensure
    Autobot::Config::Loader.config_dir = previous_config_dir if previous_config_dir
    Autobot::Plugins::Loader.clear_pending
    FileUtils.rm_rf(tmp) if tmp
  end

  it "reports bedrock-only configuration accurately" do
    tmp = TestHelper.tmp_dir
    previous_config_dir = Autobot::Config::Loader.config_dir
    config_file = tmp / "config.yml"
    File.write(config_file, <<-YAML
    providers:
      bedrock:
        access_key_id: "AKIAIOSFODNN7EXAMPLE"
        secret_access_key: "secret"
    plugins:
      sqlite:
        enabled: false
      github:
        enabled: false
      weather:
        enabled: false
    YAML
    )

    io = IO::Memory.new
    Autobot::CLI::Status.run(config_file.to_s, io)
    output = io.to_s

    output.should contain("  bedrock: ✓ configured\n")
    output.should contain("  kimi: not set\n")
  ensure
    Autobot::Config::Loader.config_dir = previous_config_dir if previous_config_dir
    Autobot::Plugins::Loader.clear_pending
    FileUtils.rm_rf(tmp) if tmp
  end
end
