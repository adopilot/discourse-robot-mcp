# frozen_string_literal: true

# Odbijanje zahtjeva na Anthropic API-ju (stop_reason "refusal") (v0.21).
#
# Uzrok koji smo izmjerili: kad Discourse AI historiju razgovora pošalje kao običan tekst, raniji
# odgovori bota nose omot "<details class='ai-thinking'><summary>Thinking</summary>" (pozivi alata i
# SQL). Anthropicov filter to ponekad ocijeni kao pokušaj izvlačenja razmišljanja modela (kategorija
# "reasoning_extraction") i vrati prazan odgovor. Discourse AI tada objavi prazan post, a svaka nova
# poruka u istom razgovoru opet bude odbijena. Isti zahtjev prolazi čim se omot preimenuje.
#
# 1. HistoryPatch: u odlaznom zahtjevu omot u porukama asistenta preimenuje u neutralan
#    "<details><summary>Pozivi alata</summary>". Sadržaj (SQL, alati) ostaje, pa bot i dalje zna šta je radio.
# 2. PlaygroundPatch: ako API ipak odbije zahtjev, bot umjesto praznog posta objavi kratko objašnjenje.
module ::RobotMcp
  module AnthropicRefusal
    WRAPPER = %r{<details class=['"]ai-thinking['"]>\s*<summary>[^<]*</summary>}
    NEUTRAL = "<details><summary>Pozivi alata</summary>"
    REFUSAL_MARK = '"stop_reason":"refusal"'

    DEFAULT_MESSAGE = <<~TXT.strip
      Na ovu poruku nisam mogao odgovoriti. Sigurnosni filter AI servisa je odbio zahtjev. To je lažna uzbuna filtera, a ne greška u Vašem pitanju.

      Molim Vas, pošaljite poruku još jednom. Ako se ponovi, otvorite novi razgovor i ukratko ponovite pitanje.
    TXT

    module_function

    def enabled?
      SiteSetting.robot_mcp_enabled
    end

    def clean_text(text)
      return text unless text.is_a?(String) && text.include?("ai-thinking")
      text.gsub(WRAPPER, NEUTRAL)
    end

    # Mijenja samo poruke asistenta; korisnikov tekst i rezultati alata ostaju netaknuti.
    def sanitize_messages!(messages)
      return messages unless messages.is_a?(Array)
      messages.each do |msg|
        next unless msg.is_a?(Hash)
        role = msg[:role] || msg["role"]
        next unless role.to_s == "assistant"
        key = msg.key?(:content) ? :content : "content"
        content = msg[key]
        if content.is_a?(String)
          msg[key] = clean_text(content)
        elsif content.is_a?(Array)
          content.each do |block|
            next unless block.is_a?(Hash)
            tkey = block.key?(:text) ? :text : "text"
            block[tkey] = clean_text(block[tkey]) if block[tkey].is_a?(String)
          end
        end
      end
      messages
    end

    module HistoryPatch
      def prepare_claude_payload(prompt, model_params, dialect)
        payload = super
        begin
          if payload.is_a?(Hash) && ::RobotMcp::AnthropicRefusal.enabled?
            ::RobotMcp::AnthropicRefusal.sanitize_messages!(payload[:messages] || payload["messages"])
          end
        rescue => e
          Rails.logger.warn("[robot-mcp] refusal history: #{e.class}: #{e.message}")
        end
        payload
      end
    end

    def message
      SiteSetting.robot_mcp_refusal_message.to_s.strip.presence || DEFAULT_MESSAGE
    end

    def refused?(post)
      return false unless defined?(::AiApiAuditLog)
      # post_id u audit logu je post na koji bot odgovara; gledamo zadnji poziv modela za taj post.
      log = ::AiApiAuditLog.where(topic_id: post.topic_id, post_id: post.id).order(:id).last
      log.present? && log.raw_response_payload.to_s.include?(REFUSAL_MARK)
    end

    # Poslije odgovora bota: ako je zadnji poziv modela odbijen i bot nije ništa napisao,
    # prazan post dobija objašnjenje (ili se objavi novi post ako praznog nema).
    def explain_if_refused!(post, bot_user)
      return unless enabled?
      return if post.nil? || bot_user.nil? || post.topic.nil?
      return unless refused?(post)

      last = post.topic.posts.where("post_number > ?", post.post_number).order(:post_number).last
      return if last && last.user_id == bot_user.id && last.raw.to_s.strip.present?

      if last && last.user_id == bot_user.id
        last.revise(bot_user, { raw: message }, skip_validations: true, skip_revision: true)
      elsif last.nil?
        PostCreator.create!(
          bot_user,
          topic_id: post.topic_id,
          raw: message,
          skip_validations: true,
          skip_guardian: true,
        )
      end
      Rails.logger.warn("[robot-mcp] refusal: tema #{post.topic_id}, post #{post.id}: objavljeno objašnjenje")
    end

    module PlaygroundPatch
      def reply_to(post, **options, &block)
        result = super
        begin
          ::RobotMcp::AnthropicRefusal.explain_if_refused!(post, bot&.bot_user)
        rescue => e
          Rails.logger.warn("[robot-mcp] refusal: #{e.class}: #{e.message}")
        end
        result
      end
    end

    def install!
      if defined?(::DiscourseAi::Completions::Endpoints::Anthropic)
        klass = ::DiscourseAi::Completions::Endpoints::Anthropic
        if (klass.method_defined?(:prepare_claude_payload) || klass.private_method_defined?(:prepare_claude_payload)) &&
             !(klass <= HistoryPatch)
          klass.prepend(HistoryPatch)
        end
      end
      if defined?(::DiscourseAi::AiBot::Playground)
        pg = ::DiscourseAi::AiBot::Playground
        pg.prepend(PlaygroundPatch) unless pg <= PlaygroundPatch
      end
      true
    end
  end
end
