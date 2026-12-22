require "../../spec_helper"

describe Autobot::Tools::RateLimiter do
  describe ".from_config" do
    it "applies configured session rate limit per session and per tool" do
      config = Autobot::Config::Config.from_yaml(<<-YAML
      tools:
        rate_limit:
          global:
            max_calls: 100
            window_seconds: 60
          session:
            max_calls: 2
            window_seconds: 60
      YAML
      )
      limiter = Autobot::Tools::RateLimiter.from_config(config.tools.try(&.rate_limit))

      2.times do
        limiter.check_limit("read_file", "chat:1").should be_nil
        limiter.record_call("read_file", "chat:1")
      end

      limiter.check_limit("read_file", "chat:1").should_not be_nil
      limiter.check_limit("read_file", "chat:2").should be_nil
      limiter.check_limit("list_dir", "chat:1").should be_nil
    end

    it "falls back to DEFAULT_SESSION_LIMIT when session is omitted" do
      config = Autobot::Config::Config.from_yaml(<<-YAML
      tools:
        rate_limit:
          global:
            max_calls: 100
            window_seconds: 60
      YAML
      )
      limiter = Autobot::Tools::RateLimiter.from_config(config.tools.try(&.rate_limit))

      Autobot::Tools::RateLimiter::DEFAULT_SESSION_LIMIT.max_calls.times do
        limiter.check_limit("read_file", "chat:1").should be_nil
        limiter.record_call("read_file", "chat:1")
      end

      limiter.check_limit("read_file", "chat:1").should_not be_nil
    end
  end
end
