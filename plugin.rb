# frozen_string_literal: true

# name: discourse-robot-mcp
# about: MCP alati za IT tim: dokumentacija u IT-Wiki, javljanje, rješavanje, zatvaranje i prebacivanje dodijeljenih tema, timski pregled obaveza i čitanje slika iz postova kroz Claude, bez lozinki
# version: 0.21.0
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

  # {robot_korisnik} u promptu agenta = korisnikovo privatno uputstvo iz profila (v0.11).
  require_relative "lib/robot_mcp/ai_user_prompt"
  RobotMcp::AiUserPrompt.install!

  # {robot_novosti} = novosti o botu koje korisnik još nije čuo, u prvom odgovoru razgovora (v0.12).
  require_relative "lib/robot_mcp/ai_news"
  RobotMcp::AiNews.install!(self)
  Discourse::Application.routes.append do
    get "/robot-mcp/novosti" => "robot_mcp/ai_news/report#show", :defaults => { format: :json }
  end

  # Zatvaranje PM-a s botom N sati poslije zadnjeg posta (v0.10).
  require_relative "lib/robot_mcp/bot_pm_autoclose"
  RobotMcp::BotPmAutoclose.install!(self)

  # Istekao razgovor s botom: provjera pri nastavku, bez tajmera i obavijesti (v0.13).
  require_relative "lib/robot_mcp/bot_pm_expiry"
  RobotMcp::BotPmExpiry.install!

  # Odbijanje na Anthropic API-ju: neutralan omot poziva alata u historiji + poruka umjesto praznog posta (v0.21).
  require_relative "lib/robot_mcp/anthropic_refusal"
  RobotMcp::AnthropicRefusal.install!

  # Linkovi na Excel izvoz uvijek dobiju klasu "attachment" (lijevi klik radi) (v0.15).
  require_relative "lib/robot_mcp/izvoz_link_class"
  RobotMcp::IzvozLinkClass.install!(self)

  # Alati za AI agente: objava na forumu uz potvrdu korisnika i čitanje priloga (v0.8).
  if defined?(::DiscourseAi) && ::DiscourseAi.respond_to?(:register_tools)
    require_relative "lib/robot_mcp/ai_forum_tools"
    RobotMcp::AiForumTools.install!(self)

    # Izvoz iz ERP MCP servisa (erp_izvoz) kao link iza prijave (v0.9).
    require_relative "lib/robot_mcp/erp_izvoz"
    DiscourseAi.register_tools([RobotMcp::ErpIzvoz::RobotPriloziIzvoz], plugin: self)
    Discourse::Application.routes.append do
      get "/robot-mcp/izvoz/:token" => "robot_mcp/erp_izvoz/izvoz#show", :constraints => { token: /[A-Za-z0-9_-]{22}/ }
    end
  end
end
