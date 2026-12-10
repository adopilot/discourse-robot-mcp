# frozen_string_literal: true

# name: discourse-robot-mcp
# about: MCP alati za IT tim: dokumentacija u IT-Wiki, javljanje, rješavanje, zatvaranje i prebacivanje dodijeljenih tema, timski pregled obaveza i čitanje slika iz postova kroz Claude, bez lozinki
# version: 0.8.0
# authors: adopilot
# url: https://github.com/adopilot/discourse-robot-mcp

enabled_site_setting :robot_mcp_enabled

module ::RobotMcp
  PLUGIN_NAME = "discourse-robot-mcp"
end

require_relative "lib/robot_mcp/secret_scanner"

after_initialize do
  require_relative "lib/robot_mcp/tools"

  RobotMcp::Tools.register!(self)

  # X-Robot-User prema ERP MCP servisu (Robot Analitičar): ko pita, za audit na servisu.
  require_relative "lib/robot_mcp/erp_user_header"
  RobotMcp::ErpUserHeader.install!

  # 1-satni keš prompta za odabrane Anthropic modele (Robot Analitičar).
  require_relative "lib/robot_mcp/anthropic_cache_ttl"
  RobotMcp::AnthropicCacheTtl.install!

  # Alati za AI agente: objava na forumu uz potvrdu korisnika i čitanje priloga (v0.8).
  if defined?(::DiscourseAi) && ::DiscourseAi.respond_to?(:register_tools)
    require_relative "lib/robot_mcp/ai_forum_tools"
    RobotMcp::AiForumTools.install!(self)
  end
end
