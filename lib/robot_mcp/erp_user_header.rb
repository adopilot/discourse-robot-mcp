# frozen_string_literal: true

# Discourse AI šalje MCP serveru samo jedno fiksno zaglavlje za prijavu. Za ERP MCP servis
# (Robot Analitičar) servis mora znati ko pita, pa za odabrane MCP servere dodajemo
# zaglavlje X-Robot-User = forumsko korisničko ime osobe kojoj bot odgovara.
#
# Fail-closed: ako se korisnik ne zna ili ime nije dozvoljeno, poziv alata se ne šalje.
module ::RobotMcp
  module ErpUserHeader
    HEADER = "X-Robot-User"
    THREAD_KEY = :robot_mcp_erp_user
    # v0.14: ID razgovora (teme) uz isto ime, za audit na MCP servisu (po razgovoru se vide svi pozivi).
    RAZGOVOR_HEADER = "X-Robot-Razgovor"
    RAZGOVOR_KEY = :robot_mcp_erp_razgovor
    VALID_USERNAME = /\A[A-Za-z0-9_.\-]{1,60}\z/

    def self.server_ids
      SiteSetting.robot_mcp_user_header_servers.to_s.split("|").filter_map { |id| id.strip.presence&.to_i }
    end

    def self.applies_to?(server_id)
      SiteSetting.robot_mcp_enabled && server_id.present? && server_ids.include?(server_id.to_i)
    end

    def self.current
      Thread.current[THREAD_KEY]
    end

    def self.razgovor
      Thread.current[RAZGOVOR_KEY]
    end

    def self.with_user(username, razgovor: nil)
      previous = Thread.current[THREAD_KEY]
      previous_razgovor = Thread.current[RAZGOVOR_KEY]
      Thread.current[THREAD_KEY] = username
      Thread.current[RAZGOVOR_KEY] = razgovor
      yield
    ensure
      Thread.current[THREAD_KEY] = previous
      Thread.current[RAZGOVOR_KEY] = previous_razgovor
    end

    # Prepend na DiscourseAi::Agents::Tools::Mcp: zapamti ko pita dok traje poziv alata.
    module ToolPatch
      def invoke
        return super unless ::RobotMcp::ErpUserHeader.applies_to?(self.class.server_id)

        username = context&.user&.username
        unless username.present? && username.match?(::RobotMcp::ErpUserHeader::VALID_USERNAME)
          return(
            failure_response(
              context,
              "Ne znam ko pita (korisničko ime nedostaje ili nije dozvoljeno), pa ERP upit nije poslan.",
            )
          )
        end

        razgovor = context&.topic_id.to_i
        razgovor = nil unless razgovor.positive?
        result = ::RobotMcp::ErpUserHeader.with_user(username, razgovor: razgovor) { super }
        # erp_izvoz: zapamti izvozId za ovaj razgovor (robot_prilozi_izvoz prihvata samo takve).
        ::RobotMcp::ErpIzvoz.remember!(self, context, result) if defined?(::RobotMcp::ErpIzvoz)
        result
      end
    end

    # Prepend na DiscourseAi::Mcp::Client: dodaj zaglavlje samo za odabrane servere.
    module ClientPatch
      private

      def default_headers(session_id:)
        headers = super
        username = ::RobotMcp::ErpUserHeader.current
        if username.present? && ::RobotMcp::ErpUserHeader.applies_to?(server&.id)
          headers[::RobotMcp::ErpUserHeader::HEADER] = username
          razgovor = ::RobotMcp::ErpUserHeader.razgovor
          headers[::RobotMcp::ErpUserHeader::RAZGOVOR_HEADER] = razgovor.to_s if razgovor
        end
        headers
      end
    end

    def self.install!
      return false unless defined?(::DiscourseAi::Agents::Tools::Mcp) && defined?(::DiscourseAi::Mcp::Client)

      ::DiscourseAi::Agents::Tools::Mcp.prepend(ToolPatch) unless ::DiscourseAi::Agents::Tools::Mcp <= ToolPatch
      ::DiscourseAi::Mcp::Client.prepend(ClientPatch) unless ::DiscourseAi::Mcp::Client <= ClientPatch
      true
    end
  end
end
