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

    def self.install!
      return false unless defined?(::DiscourseAi::Completions::Endpoints::Anthropic)

      klass = ::DiscourseAi::Completions::Endpoints::Anthropic
      return false unless klass.method_defined?(:apply_anthropic_cache_control!) ||
        klass.private_method_defined?(:apply_anthropic_cache_control!)

      klass.prepend(EndpointPatch) unless klass <= EndpointPatch
      true
    end
  end
end
