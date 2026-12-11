# frozen_string_literal: true

# Korisnikovo uputstvo za AI bota (v0.11).
#
# Korisnik u svom profilu popuni privatno korisničko polje (textarea, vide ga samo on i staff),
# npr. "Moje uputstvo za Analitičara". U system promptu agenta oznaka {robot_korisnik} se zamijeni
# tim tekstom za korisnika koji pita. Zamjena ide kroz BotContext#lookup_template_param, isti
# mehanizam kao {username} ili {date}; ubačeni tekst se ne obrađuje ponovo kao oznaka.
module RobotMcp
  module AiUserPrompt
    PLACEHOLDER = "robot_korisnik"
    MAX_CHARS = 2048
    EMPTY_TEXT = "(korisnik nije popunio svoje uputstvo)"

    module_function

    def install!
      return unless defined?(::DiscourseAi::Agents::BotContext)
      ::DiscourseAi::Agents::BotContext.prepend(ContextPatch)
    end

    def field_id
      SiteSetting.robot_mcp_user_prompt_field_id.to_i
    end

    def text_for(user)
      return EMPTY_TEXT if user.nil? || field_id <= 0
      raw = user.custom_fields["#{::User::USER_FIELD_PREFIX}#{field_id}"].to_s.strip
      raw.blank? ? EMPTY_TEXT : raw[0, MAX_CHARS]
    end

    module ContextPatch
      def lookup_template_param(key)
        return ::RobotMcp::AiUserPrompt.text_for(user) if key == ::RobotMcp::AiUserPrompt::PLACEHOLDER
        super
      end
    end
  end
end
