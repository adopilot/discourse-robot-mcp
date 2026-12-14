# frozen_string_literal: true

# Linkovi na Excel izvoz (v0.15).
#
# Link /robot-mcp/izvoz/<token> je putanja koju servira server, ne Ember ruta. Običan link Discourse
# otvara kroz klijentski router (lijevi klik = 404), a "otvori u novom tabu" radi. Linkovi sa klasom
# "attachment" idu kroz click-track i puni zahtjev prema serveru (v0.9.1). Bot ponekad sam napiše
# običan markdown link bez "|attachment"; zato klasu dodajemo pri obradi svakog posta.
# Link se otvara u novom tabu (target=_blank), pa razgovor ostaje otvoren.
module RobotMcp
  module IzvozLinkClass
    PREFIX = "/robot-mcp/izvoz/"

    module_function

    def install!(plugin)
      plugin.on(:post_process_cooked) do |doc, _post|
        ::RobotMcp::IzvozLinkClass.fix(doc)
      rescue => e
        Rails.logger.warn("[robot-mcp] izvoz link class: #{e.class}: #{e.message}")
      end
    end

    def fix(doc)
      doc.css("a[href^=\"#{PREFIX}\"]").each do |a|
        classes = a["class"].to_s.split
        a["class"] = (classes + ["attachment"]).uniq.join(" ") unless classes.include?("attachment")
        # v0.16: novi tab, da korisnik ne napusti razgovor (na mobitelu "back" je inače nužan).
        # Discourse click-track za link sa target="_blank" radi window.open umjesto redirectTo.
        a["target"] = "_blank"
        a["rel"] = "noopener noreferrer"
      end
      doc
    end
  end
end
