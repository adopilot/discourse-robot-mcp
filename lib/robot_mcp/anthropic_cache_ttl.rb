# frozen_string_literal: true

# Discourse AI keširanje prompta (Anthropic) uvijek šalje cache_control bez trajanja, tj. 5 minuta.
# Korisnici analitičara prave pauze 5–15 min između pitanja, pa bi se cijela historija razgovora
# upisivala ponovo. Za odabrane LLM modele (postavka robot_mcp_cache_1h_llm_ids) dodajemo ttl "1h".
# Upis u 1-satni keš košta 2x običan ulaz (umjesto 1,25x), čitanje je isto.
module ::RobotMcp
  module AnthropicCacheTtl
    TTL = "1h"

    def self.llm_ids
      SiteSetting.robot_mcp_cache_1h_llm_ids.to_s.split("|").filter_map { |id| id.strip.presence&.to_i }
    end

    def self.applies_to?(llm_model)
      SiteSetting.robot_mcp_enabled && llm_model&.id.present? && llm_ids.include?(llm_model.id)
    end

    # Postavi ttl na svaki cache_control u payloadu (poruke, a i system/tools ako ih ima).
    def self.set_ttl!(node)
      case node
      when Hash
        node.each do |key, value|
          if key.to_s == "cache_control" && value.is_a?(Hash)
            value[:ttl] = TTL
          else
            set_ttl!(value)
          end
        end
      when Array
        node.each { |item| set_ttl!(item) }
      end
      node
    end

    module EndpointPatch
      def apply_anthropic_cache_control!(payload, prompt)
        result = super
        ::RobotMcp::AnthropicCacheTtl.set_ttl!(payload) if ::RobotMcp::AnthropicCacheTtl.applies_to?(llm_model)
        result
      end
    end

    # v0.19: dodatne tačke keširanja na kraj tools i na system prompt (uz zadnju poruku koju Discourse AI
    # već označava). Redoslijed prefiksa je tools -> system -> messages, pa promjena system prompta
    # (npr. {robot_novosti} u 2. poruci) ili poruka više ne poništava keš alata, a keš alata + system
    # prompta dijele svi razgovori i korisnici. Samo za modele iz robot_mcp_cache_1h_llm_ids.
    def self.add_prefix_breakpoints!(payload)
      cc = { type: "ephemeral", ttl: TTL }

      tools = payload[:tools]
      if tools.is_a?(Array) && tools.last.is_a?(Hash) && tools.last[:cache_control].nil?
        payload[:tools] = tools[0...-1] + [tools.last.merge(cache_control: cc.dup)]
      end

      system = payload[:system]
      if system.is_a?(String) && system.present?
        payload[:system] = [{ type: "text", text: system, cache_control: cc.dup }]
      end
      payload
    end

    module PreparePatch
      def prepare_claude_payload(prompt, model_params, dialect)
        payload = super
        begin
          if payload.is_a?(Hash) && ::RobotMcp::AnthropicCacheTtl.applies_to?(llm_model) &&
               payload[:messages].is_a?(Array) &&
               payload[:messages].last.to_s.include?("cache_control")
            ::RobotMcp::AnthropicCacheTtl.add_prefix_breakpoints!(payload)
          end
        rescue => e
          Rails.logger.warn("[robot-mcp] cache prefix: #{e.class}: #{e.message}")
        end
        payload
      end
    end

    def self.install!
      return false unless defined?(::DiscourseAi::Completions::Endpoints::Anthropic)

      klass = ::DiscourseAi::Completions::Endpoints::Anthropic
      return false unless klass.method_defined?(:apply_anthropic_cache_control!) ||
        klass.private_method_defined?(:apply_anthropic_cache_control!)

      klass.prepend(EndpointPatch) unless klass <= EndpointPatch
      if (klass.method_defined?(:prepare_claude_payload) || klass.private_method_defined?(:prepare_claude_payload)) &&
           !(klass <= PreparePatch)
        klass.prepend(PreparePatch)
      end
      true
    end
  end
end
