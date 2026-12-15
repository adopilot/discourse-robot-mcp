# frozen_string_literal: true

# Novosti za AI bota (v0.12).
#
# Jedna forum tema = lista novosti; svaka objava od #2 nadalje (autor iz staffa) je jedna novost.
# Placeholder {robot_novosti} u system promptu agenta daje novosti koje korisnik još nije čuo
# (ili treba podsjetnik). Ponuda se slaže uz prvu poruku PM razgovora, a od v0.20 se isti tekst vraća u svim
# porukama tog razgovora (system prompt se ne mijenja, pa keš historije ostaje).
#
# Evidencija (PluginStore, plugin "robot_mcp_novosti"):
#   "u<user_id>"  => { "<post_id>" => [topic_id, ...] }   u kojim razgovorima je novost spomenuta
#   "o<topic_id>" => { "user_id" => .., "ids" => [post_id, ...] }  ponuđeno u tom razgovoru
# Ponuda se upiše kad se prompt složi; kao "spomenuto" se računa tek kad bot objavi odgovor
# u tom razgovoru (post_created). Isti razgovor se ne broji dvaput.
module RobotMcp
  module AiNews
    PLACEHOLDER = "robot_novosti"
    STORE = "robot_mcp_novosti"
    MAX_CHARS = 1200
    EMPTY_TEXT = "(nema novosti za ovaj razgovor)"

    module_function

    def install!(plugin)
      if defined?(::DiscourseAi::Agents::BotContext)
        ::DiscourseAi::Agents::BotContext.prepend(ContextPatch)
      end

      plugin.on(:post_created) do |post, _opts, _user|
        ::RobotMcp::AiNews.handle_bot_post(post)
      rescue => e
        Rails.logger.warn("[robot-mcp] novosti: #{e.class}: #{e.message}")
      end
    end

    def topic_id = SiteSetting.robot_mcp_news_topic_id.to_i
    def max_mentions = SiteSetting.robot_mcp_news_max_mentions.to_i
    def per_conversation = SiteSetting.robot_mcp_news_per_conversation.to_i
    def max_age_days = SiteSetting.robot_mcp_news_max_age_days.to_i

    def enabled?
      topic_id > 0 && max_mentions > 0 && per_conversation > 0
    end

    # Aktivne novosti: objave #2+ u temi novosti, od staffa, nisu obrisane/skrivene, nisu prestare.
    def active_posts
      scope =
        ::Post
          .where(topic_id: topic_id, post_type: ::Post.types[:regular], hidden: false, deleted_at: nil)
          .where("post_number > 1")
          .where(user_id: ::User.where("admin OR moderator").select(:id))
      scope = scope.where("posts.created_at > ?", max_age_days.days.ago) if max_age_days > 0
      scope.order(created_at: :desc).to_a
    end

    def user_log(user_id)
      ::PluginStore.get(STORE, "u#{user_id}") || {}
    end

    # Novosti koje treba ponuditi korisniku u NOVOM razgovoru: prvo nikad spomenute, pa podsjetnici.
    def pending_for(user)
      log = user_log(user.id)
      active_posts
        .map { |p| [p, Array(log[p.id.to_s]).size] }
        .select { |_p, n| n < max_mentions }
        .sort_by { |p, n| [n, -p.created_at.to_i] }
        .first(per_conversation)
    end

    # v0.20: ista ponuda se prikazuje u SVIM porukama razgovora (ne samo u prvoj), da se system prompt
    # ne mijenja usred razgovora (promjena poništava keš historije). Bilješka niže govori modelu da
    # novosti doda samo jednom.
    REPEAT_NOTE = "(Ova ponuda ostaje ista u cijelom razgovoru. Dio \"💡 Usput, novo:\" dodaj samo na kraju " \
                  "PRVOG odgovora u ovom razgovoru; ako si ga već napisao u ranijem odgovoru, NE ponavljaj ga.)"

    def render(items)
      return EMPTY_TEXT if items.empty?
      body =
        items
          .map do |p, n|
            kind = n.zero? ? "prvi put" : "podsjetnik, već spomenuto #{n}x"
            "[Novost ##{p.post_number}, #{kind}, objavljeno #{p.created_at.to_date.strftime("%d.%m.%Y")}]\n" \
              "#{p.raw.to_s.strip[0, MAX_CHARS]}"
          end
          .join("\n\n")
      "#{REPEAT_NOTE}\n\n#{body}"
    end

    # Poziva se iz BotContext#lookup_template_param.
    def text_for(context)
      return EMPTY_TEXT unless enabled?
      user = context.user
      return EMPTY_TEXT if user.nil? || user.id.to_i <= 0 || context.post_id.blank?
      post = ::Post.find_by(id: context.post_id)
      return EMPTY_TEXT if post.nil? || !post.topic&.private_message?
      return EMPTY_TEXT if post.topic_id == topic_id

      key = "o#{post.topic_id}"
      offer = ::PluginStore.get(STORE, key)
      if offer.is_a?(Hash) && offer["user_id"] == user.id
        # Isti razgovor (više LLM poziva ili kasnije poruke): isti tekst, da prompt ostane identičan.
        return offer["text"] if offer["text"].present?
        log = user_log(user.id)
        items =
          ::Post
            .where(id: Array(offer["ids"]))
            .order(created_at: :desc)
            .map { |p| [p, Array(log[p.id.to_s]).reject { |t| t == post.topic_id }.size] }
        return render(items)
      end

      # Nova ponuda samo uz prvu poruku PM razgovora.
      return EMPTY_TEXT if post.post_number != 1

      items = pending_for(user)
      text = render(items)
      if items.any?
        ::PluginStore.set(STORE, key, { "user_id" => user.id, "ids" => items.map { |p, _| p.id }, "text" => text })
      end
      text
    end

    def bot_user?(user)
      user.present? && user.id.to_i < 0 && user.id != ::Discourse::SYSTEM_USER_ID
    end

    # Bot je odgovorio u razgovoru s ponudom: zabilježi novosti kao spomenute.
    def handle_bot_post(post)
      return unless enabled?
      return unless bot_user?(post.user)
      return unless post.topic&.private_message?
      key = "o#{post.topic_id}"
      offer = ::PluginStore.get(STORE, key)
      return unless offer.is_a?(Hash) && offer["user_id"].present?
      uid = offer["user_id"]
      log = user_log(uid)
      Array(offer["ids"]).each do |pid|
        topics = Array(log[pid.to_s])
        log[pid.to_s] = (topics + [post.topic_id]).uniq
      end
      ::PluginStore.set(STORE, "u#{uid}", log)
      offer["done"] = true
      ::PluginStore.set(STORE, key, offer)
      Rails.logger.info("[robot-mcp] novosti spomenute user=#{uid} topic=#{post.topic_id} ids=#{offer["ids"].inspect}")
    end

    # Pregled za staff: ko je koju novost dobio i koliko puta.
    def report
      users = {}
      rows =
        ::PluginStoreRow.where(plugin_name: STORE).where("key LIKE 'u%'").map do |r|
          uid = r.key.delete_prefix("u").to_i
          [uid, ::PluginStore.cast_value(r.type_name, r.value)]
        end
      ::User.where(id: rows.map(&:first)).each { |u| users[u.id] = u.username }
      active_posts.map do |p|
        {
          novost: p.post_number,
          post_id: p.id,
          pocetak: p.raw.to_s.strip.lines.first.to_s.strip[0, 120],
          korisnici:
            rows.filter_map do |uid, log|
              topics = Array((log || {})[p.id.to_s])
              { korisnik: users[uid], puta: topics.size, razgovori: topics } if topics.any?
            end,
        }
      end
    end

    module ContextPatch
      def lookup_template_param(key)
        return ::RobotMcp::AiNews.text_for(self) if key == ::RobotMcp::AiNews::PLACEHOLDER
        super
      end
    end

    class ReportController < ::ApplicationController
      requires_plugin ::RobotMcp::PLUGIN_NAME
      before_action :ensure_staff

      def show
        render json: { tema: ::RobotMcp::AiNews.topic_id, novosti: ::RobotMcp::AiNews.report }
      end
    end
  end
end
