# frozen_string_literal: true

# Zatvaranje razgovora s AI botom poslije N sati mirovanja (v0.10).
#
# Discourse ima tajmer "zatvori N sati poslije zadnjeg posta", ali ga automatski postavlja samo
# za teme u kategorijama (auto_close_hours). Za privatne poruke ga postavljamo ovdje: kad bot iz
# robot_mcp_bot_pm_autoclose_bots napiše post u PM-u koji još nema tajmer, postavi se tajmer
# (vlasnik system). Svaki sljedeći post ga Discourse sam pomjera (PostCreator#update_topic_auto_close),
# pa razgovor koji je u toku nikad nije prekinut. Cilj: dugi razgovori ne nose cijelu historiju
# (trošak), a korisnik za novo pitanje otvara novu temu.
module RobotMcp
  module BotPmAutoclose
    module_function

    def install!(plugin)
      plugin.on(:post_created) do |post, _opts, _user|
        ::RobotMcp::BotPmAutoclose.handle(post)
      rescue => e
        Rails.logger.warn("[robot-mcp] pm autoclose: #{e.class}: #{e.message}")
      end
    end

    def hours
      SiteSetting.robot_mcp_bot_pm_autoclose_hours.to_i
    end

    def bot_usernames
      SiteSetting.robot_mcp_bot_pm_autoclose_bots.to_s.split("|").map { |u| u.strip.downcase }.reject(&:blank?)
    end

    def handle(post)
      return if hours <= 0
      return if post.user.nil? || !bot_usernames.include?(post.user.username_lower)
      topic = post.topic
      return if topic.nil? || !topic.private_message? || topic.closed?
      return if topic.public_topic_timer.present?

      topic.set_or_create_timer(
        TopicTimer.types[:close],
        nil,
        by_user: Discourse.system_user,
        based_on_last_post: true,
        duration_minutes: hours * 60,
      )
      Rails.logger.info("[robot-mcp] pm autoclose tajmer topic=#{topic.id} sati=#{hours}")
    end
  end
end
