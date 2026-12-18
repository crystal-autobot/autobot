module Autobot
  module CLI
    module Status
      def self.run(config_path : String?, io : IO = STDOUT) : Nil
        config_file = Config::Loader.resolve_display_path(config_path)
        config_exists = File.exists?(config_file)

        io.puts LOGO.strip
        io.puts "autobot v#{VERSION} Status\n"

        mark = config_exists ? "✓" : "✗"
        io.puts "Config:    #{config_file} #{mark}"

        if config_exists
          config = Config::Loader.load(config_path)

          # Workspace
          workspace = config.workspace_path
          ws_mark = Dir.exists?(workspace) ? "✓" : "✗"
          io.puts "Workspace: #{workspace} #{ws_mark}"

          # Model
          io.puts "Model:     #{config.default_model}"

          # Providers
          io.puts "\nProviders:"
          if p = config.providers
            p.each_status do |name, configured|
              status = configured ? "✓ configured" : "not set"
              io.puts "  #{name}: #{status}"
            end
          end

          # Channels
          io.puts "\nChannels:"
          if ch = config.channels
            tg = ch.telegram
            io.puts "  Telegram: #{tg.try(&.enabled?) ? "✓ enabled" : "disabled"}"
            sl = ch.slack
            io.puts "  Slack:    #{sl.try(&.enabled?) ? "✓ enabled" : "disabled"}"
            wa = ch.whatsapp
            io.puts "  WhatsApp: #{wa.try(&.enabled?) ? "✓ enabled" : "disabled"}"
          end

          # Cron
          cron_path = config.cron_store_path
          if File.exists?(cron_path)
            cron_service = Cron::Service.new(cron_path)
            jobs = cron_service.list_jobs(include_disabled: true)
            enabled = jobs.count(&.enabled?)
            io.puts "\nCron: #{jobs.size} jobs (#{enabled} enabled)"
          end

          # Plugins
          tool_registry = Tools::Registry.new
          plugin_registry = SetupHelper.load_plugins(config, tool_registry)
          if plugin_registry.size > 0
            io.puts "\nPlugins: #{plugin_registry.size}"
            plugin_registry.all_metadata.each do |meta|
              io.puts "  #{meta["name"]} v#{meta["version"]} - #{meta["description"]}"
            end
          end
        else
          io.puts "\nRun 'autobot new <name>' to create a bot."
        end
      end
    end
  end
end
