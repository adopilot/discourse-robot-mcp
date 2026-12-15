# frozen_string_literal: true

# Linkovi na Excel izvoz (v0.15).
#
# Link /robot-mcp/izvoz/<token> je putanja koju servira server, ne Ember ruta. Običan link Discourse
# otvara kroz klijentski router (lijevi klik = 404), a "otvori u novom tabu" radi. Linkovi sa klasom
# "attachment" idu kroz click-track i puni zahtjev prema serveru (v0.9.1). Bot ponekad sam napiše
# običan markdown link bez "|attachment"; zato klasu dodajemo pri obradi svakog posta.
# v0.17: BEZ target=_blank. Discourse za a.attachment[target=_blank] sam radi window.open, a
# discourse-topic ignorise povratnu vrijednost (nema preventDefault), pa browser otvori jos jedan
# tab = dva downloada. Bez targeta radi redirectTo (puni zahtjev), a download ne napusta stranicu.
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
        # v0.17: ukloni target/rel koje je dodala v0.16 (davali su dupli download).
        a.remove_attribute("target")
        a.remove_attribute("rel")
        # v0.18: interceptClick bi inace uradio DiscourseURL.routeTo (Ember ruta = 404 stranica
        # poslije downloada). data-auto-route ga preskace; click-track (attachment) radi puni zahtjev.
        a["data-auto-route"] = "true"
      end
      doc
    end
  end
end
