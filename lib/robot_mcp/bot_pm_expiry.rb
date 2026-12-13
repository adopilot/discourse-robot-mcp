# frozen_string_literal: true

# Zaključavanje isteklog razgovora s AI botom, uz provjeru tek pri nastavku (v0.13).
#
# Umjesto tajmera (v0.10), koji korisniku šalje obavijest o zatvaranju, razgovor se provjerava tek kad
# korisnik napiše novi post. Ako je od prethodnog posta u temi prošlo više od N sati, model se NE
# poziva (nema troška tokena): bot objavi kratku ljubaznu poruku, a tema se tiho zaključa
# (silent = bez obavijesti). Radi samo u PM-ovima s botovima iz robot_mcp_bot_pm_expiry_bots.
# Ako je tema već zatvorena (npr. staff i dalje može pisati), bot u njoj ne odgovara.
module RobotMcp
  module BotPmExpiry
    DEFAULT_MESSAGE = <<~TXT.strip
      Poštovani/a,

      hvala Vam na razgovoru. Zbog uštede potrošnje i radne snage AI bota, koja se plaća pravim novcem, razgovori s botom se nakon %{sati} sati neaktivnosti sami zaključavaju.

      Hvala na razumijevanju. Molimo Vas, otvorite novi razgovor.
    TXT

    module_function

    def install!
      return unless defined?(::DiscourseAi::AiBot::Playground)
      ::DiscourseAi::AiBot::Playground.singleton_class.prepend(PlaygroundPatch)
    end

    def hours
      SiteSetting.robot_mcp_bot_pm_expiry_hours.to_i
    end

    def bot_usernames
      SiteSetting.robot_mcp_bot_pm_expiry_bots.to_s.split("|").map { |u| u.strip.downcase }.reject(&:blank?)
    end

    # Vraća true ako je odgovor bota zaustavljen (istekao razgovor ili zatvorena tema).
    def block?(post)
      return false if hours <= 0
      topic = post.topic
      return false if topic.nil? || !topic.private_message?
      return false if post.user_id.to_i <= 0 # bot piše sam sebi: ne diramo

      bots = bot_usernames
      return false if bots.empty?
      bot_user = topic.posts.joins(:user).where(users: { username_lower: bots }).order(:post_number).last&.user
      return false if bot_user.nil?

      if topic.closed?
        Rails.logger.info("[robot-mcp] pm expiry: tema #{topic.id} je zatvorena, bot ne odgovara")
        return true
      end

      prev = topic.posts.where.not(id: post.id).where("post_number < ?", post.post_number).maximum(:created_at)
      return false if prev.nil? || post.created_at - prev <= hours.hours

      announce_and_close!(topic, bot_user)
      true
    end

    def message
      text = SiteSetting.robot_mcp_bot_pm_expiry_message.to_s.strip
      text = DEFAULT_MESSAGE if text.blank?
      text.gsub("%{sati}", hours.to_s)
    end

    def announce_and_close!(topic, bot_user)
      PostCreator.create!(bot_user, topic_id: topic.id, raw: message, skip_validations: true)
      topic.reload.update_status("closed", true, Discourse.system_user, silent: true)
      Rails.logger.info("[robot-mcp] pm expiry: tema #{topic.id} zaključana (gap > #{hours} h)")
    end

    module PlaygroundPatch
      def schedule_reply(post, *args, **kwargs, &blk)
        begin
          return if ::RobotMcp::BotPmExpiry.block?(post)
        rescue => e
          Rails.logger.warn("[robot-mcp] pm expiry: #{e.class}: #{e.message}")
        end
        super
      end
    end
  end
end
