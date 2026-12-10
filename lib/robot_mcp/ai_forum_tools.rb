# frozen_string_literal: true

# Alati za discourse-ai agente (npr. Robot Analitičar): objava na forumu u ime korisnika
# koji pita, uz obaveznu potvrdu, i čitanje priloga iz razgovora.
#
# Pravila:
# - sve ide u ime korisnika koji pita (context.user) i s njegovim pravima (Guardian);
# - objava ide u dva koraka: forum_nacrt pravi nacrt, forum_objavi ga objavljuje tek kad je
#   korisnik POSLIJE nacrta napisao kratku potvrdu ("objavi", "pošalji", "da"). Provjeru radi
#   plugin, ne model;
# - alati rade samo u privatnoj poruci s botom;
# - prilog_procitaj čita samo fajlove priložene u ovom razgovoru.
module ::RobotMcp
  module AiForumTools
    STORE_PREFIX = "nacrt:"
    DRAFT_TTL = 2.hours
    MAX_RAW = 30_000
    MAX_TITLE = 255
    MAX_RECIPIENTS = 10
    DAILY_LIMIT = 30

    CONFIRM_WORDS = %w[da objavi pošalji posalji ok okej može moze potvrđujem potvrdjujem potvrdi važi vazi].freeze
    FILLER_WORDS = %w[molim te ga je to samo naprijed u redu uredu hvala slobodno i sada sad onda tako].freeze

    module_function

    def enabled?
      SiteSetting.robot_mcp_enabled
    end

    # Kratka poruka sastavljena samo od riječi potvrde (npr. "objavi", "da, pošalji", "ok, može").
    def confirmation?(raw)
      words = raw.to_s.downcase.scan(/[[:alpha:]]+/)
      return false if words.empty? || words.size > 6
      words.any? { |w| CONFIRM_WORDS.include?(w) } &&
        words.all? { |w| CONFIRM_WORDS.include?(w) || FILLER_WORDS.include?(w) }
    end

    def store_get(id)
      return nil unless id.to_s.match?(/\A[a-f0-9]{16}\z/)
      data = PluginStore.get(::RobotMcp::PLUGIN_NAME, "#{STORE_PREFIX}#{id}")
      data.is_a?(Hash) ? data.with_indifferent_access : nil
    end

    def store_set(id, data)
      PluginStore.set(::RobotMcp::PLUGIN_NAME, "#{STORE_PREFIX}#{id}", data)
    end

    def split_list(value)
      value.to_s.split(/[,;\s]+/).map { |v| v.delete_prefix("@").strip }.reject(&:blank?).uniq
    end

    def find_category(value)
      v = value.to_s.strip
      return nil if v.blank?
      return Category.find_by(id: v.to_i) if v.match?(/\A\d+\z/)
      Category.where("LOWER(name) = ?", v.downcase).first || Category.find_by(slug: v.downcase.parameterize)
    end

    # Ko će vidjeti objavu: upozorenje da brojke iz ERP-a postaju vidljive čitaocima.
    def category_audience(category)
      return "nepoznato" unless category
      if category.read_restricted
        groups = category.category_groups.includes(:group).map { |cg| cg.group&.name }.compact
        "kategorija #{category.name}: samo grupe #{groups.join(", ")}"
      else
        "kategorija #{category.name}: svi prijavljeni korisnici foruma"
      end
    end

    module Common
      def available_for_context?(context)
        ::RobotMcp::AiForumTools.enabled? && context&.user.present? && context.private_message &&
          context.topic_id.present?
      end

      private

      def user
        context.user
      end

      def user_guardian
        Guardian.new(user)
      end

      def conversation_ok?
        user.present? && context.private_message && context.topic_id.present?
      end
    end

    class ForumNacrt < ::DiscourseAi::Agents::Tools::Tool
      include Common
      extend Common

      def self.name
        "forum_nacrt"
      end

      def self.signature
        {
          name: name,
          description:
            "Pripremi NACRT objave na forumu u ime korisnika s kojim razgovaraš: nova tema, odgovor u postojeću " \
              "temu ili nova privatna poruka kolegama. Ništa ne objavljuje. Poslije poziva pokaži korisniku " \
              "naslov, tekst, gdje ide i ko će to vidjeti, i zamoli ga da napiše \"da, objavi to\" ako se slaže (forum ne prima poruku kraću od 10 znakova, pa samo \"objavi\" ne prolazi). Tek " \
              "kad korisnik u NOVOJ poruci potvrdi, pozovi forum_objavi s istim nacrt_id. Za spominjanje kolege " \
              "u tekstu piši @korisnickoime.",
          parameters: [
            {
              name: "vrsta",
              description: "tema = nova tema u kategoriji; odgovor = odgovor u postojeću temu; poruka = nova privatna poruka",
              type: "string",
              enum: %w[tema odgovor poruka],
              required: true,
            },
            { name: "tekst", description: "tekst objave (Markdown)", type: "string", required: true },
            { name: "naslov", description: "naslov (obavezan za temu i poruku)", type: "string" },
            { name: "kategorija", description: "naziv ili ID kategorije (za temu)", type: "string" },
            { name: "tema_id", description: "ID postojeće teme (za odgovor)", type: "integer" },
            {
              name: "primaoci",
              description: "korisnička imena primalaca, odvojena zarezom (za poruku), npr. \"AlmaG, Berina\"",
              type: "string",
            },
            { name: "tagovi", description: "opcioni tagovi teme, odvojeni zarezom", type: "string" },
          ],
        }
      end

      def invoke
        return error_response("Ovaj alat radi samo u privatnoj poruci s botom.") unless conversation_ok?

        raw = parameters[:tekst].to_s.strip
        return error_response("Tekst je prazan.") if raw.blank?
        return error_response("Tekst je predug (najviše #{MAX_RAW} znakova).") if raw.length > MAX_RAW

        findings = ::RobotMcp::SecretScanner.scan("#{parameters[:naslov]}\n#{raw}")
        if findings.any?
          return error_response(
            "Tekst izgleda kao da sadrži lozinku ili ključ (#{findings.map { |f| f[:kind] }.uniq.join(", ")}). Ukloni to iz teksta.",
          )
        end

        draft = { user_id: user.id, pm_topic_id: context.topic_id, vrsta: parameters[:vrsta].to_s, raw: raw }
        result = build(draft)
        return result if result[:status] == "error"

        id = SecureRandom.hex(8)
        draft[:created_at] = Time.zone.now.iso8601
        draft[:after_post_number] = Topic.where(id: context.topic_id).pick(:highest_post_number).to_i
        draft[:used] = false
        ::RobotMcp::AiForumTools.store_set(id, draft)

        result.merge(
          status: "nacrt",
          nacrt_id: id,
          sljedeci_korak:
            "Pokaži korisniku nacrt (gdje ide, ko vidi, naslov, tekst) i traži da napiše \"da, objavi to\" (samo \"objavi\" je prekratko za forum). Ne zovi forum_objavi prije njegove nove poruke.",
        )
      end

      def description_args
        { vrsta: parameters[:vrsta].to_s }
      end

      private

      def build(draft)
        g = user_guardian
        title = parameters[:naslov].to_s.strip
        case draft[:vrsta]
        when "tema"
          return error_response("Naslov je obavezan.") if title.blank?
          return error_response("Naslov je predug.") if title.length > MAX_TITLE
          category = ::RobotMcp::AiForumTools.find_category(parameters[:kategorija])
          return error_response("Kategorija nije pronađena: #{parameters[:kategorija]}") unless category
          unless g.can_create_topic_on_category?(category)
            return error_response("Korisnik #{user.username} ne smije otvarati teme u kategoriji #{category.name}.")
          end
          tags = ::RobotMcp::AiForumTools.split_list(parameters[:tagovi])
          draft.merge!(title: title, category_id: category.id, tags: tags)
          {
            status: "ok",
            gdje: "nova tema u kategoriji #{category.name}",
            ko_vidi: ::RobotMcp::AiForumTools.category_audience(category),
            naslov: title,
            tagovi: tags,
          }
        when "odgovor"
          topic = Topic.find_by(id: parameters[:tema_id].to_i)
          return error_response("Tema nije pronađena.") unless topic && g.can_see?(topic)
          return error_response("Ovo je razgovor s botom; odgovor ovdje nije potreban.") if topic.id == context.topic_id
          unless g.can_create_post_on_topic?(topic)
            return error_response("Korisnik #{user.username} ne smije odgovarati u temi \"#{topic.title}\".")
          end
          audience =
            if topic.private_message?
              "privatna poruka: #{topic.allowed_users.pluck(:username).join(", ")}"
            else
              ::RobotMcp::AiForumTools.category_audience(topic.category)
            end
          draft.merge!(topic_id: topic.id)
          { status: "ok", gdje: "odgovor u temi \"#{topic.title}\" (#{topic.url})", ko_vidi: audience }
        when "poruka"
          return error_response("Naslov je obavezan.") if title.blank?
          return error_response("Naslov je predug.") if title.length > MAX_TITLE
          names = ::RobotMcp::AiForumTools.split_list(parameters[:primaoci])
          return error_response("Navedi bar jednog primaoca.") if names.empty?
          return error_response("Najviše #{MAX_RECIPIENTS} primalaca.") if names.size > MAX_RECIPIENTS
          users = User.where(username_lower: names.map(&:downcase)).where("id > 0").to_a
          missing = names.map(&:downcase) - users.map(&:username_lower)
          return error_response("Nepoznati korisnici: #{missing.join(", ")}") if missing.any?
          users.reject! { |u| u.id == user.id }
          return error_response("Navedi bar jednog primaoca osim sebe.") if users.empty?
          blocked = users.reject { |u| g.can_send_private_message?(u) }
          if blocked.any?
            return error_response("Korisnik #{user.username} ne može poslati poruku: #{blocked.map(&:username).join(", ")}")
          end
          draft.merge!(title: title, recipients: users.map(&:username))
          {
            status: "ok",
            gdje: "nova privatna poruka",
            ko_vidi: "samo #{user.username} i #{users.map(&:username).join(", ")}",
            naslov: title,
          }
        else
          error_response("Vrsta mora biti tema, odgovor ili poruka.")
        end
      end
    end

    class ForumObjavi < ::DiscourseAi::Agents::Tools::Tool
      include Common
      extend Common

      def self.name
        "forum_objavi"
      end

      def self.signature
        {
          name: name,
          description:
            "Objavi nacrt napravljen alatom forum_nacrt. Zovi SAMO kad je korisnik u novoj poruci, poslije " \
              "nacrta, potvrdio objavu (npr. \"da, objavi to\", \"objavi molim te\"). Plugin to provjerava i odbija " \
              "objavu bez potvrde. Ako korisnik traži izmjene, napravi novi nacrt.",
          parameters: [
            { name: "nacrt_id", description: "nacrt_id iz forum_nacrt", type: "string", required: true },
          ],
        }
      end

      def invoke
        return error_response("Ovaj alat radi samo u privatnoj poruci s botom.") unless conversation_ok?

        id = parameters[:nacrt_id].to_s.strip
        draft = ::RobotMcp::AiForumTools.store_get(id)
        return error_response("Nacrt nije pronađen. Napravi novi nacrt.") unless draft
        unless draft[:user_id] == user.id && draft[:pm_topic_id] == context.topic_id
          return error_response("Nacrt nije pronađen. Napravi novi nacrt.")
        end
        return error_response("Ovaj nacrt je već objavljen.") if draft[:used]
        if Time.zone.parse(draft[:created_at].to_s) < DRAFT_TTL.ago
          return error_response("Nacrt je istekao (stariji od 2 sata). Napravi novi nacrt.")
        end

        unless confirmed?(draft)
          return error_response(
            "Korisnik nije potvrdio objavu. Pokaži mu nacrt i traži da u novoj poruci napiše \"da, objavi to\".",
          )
        end

        begin
          RateLimiter.new(user, "robot_mcp_forum_objavi", DAILY_LIMIT, 1.day).performed!
        rescue RateLimiter::LimitExceeded
          return error_response("Dnevni limit objava preko bota (#{DAILY_LIMIT}) je potrošen.")
        end

        post = create_post(draft)
        return post if post.is_a?(Hash)

        draft[:used] = true
        draft[:post_id] = post.id
        draft[:published_at] = Time.zone.now.iso8601
        ::RobotMcp::AiForumTools.store_set(id, draft)
        Rails.logger.info(
          "[robot-mcp] forum_objavi user=#{user.username} vrsta=#{draft[:vrsta]} post=#{post.id} pm=#{context.topic_id}",
        )

        { status: "objavljeno", url: post.full_url, tema: post.topic.title }
      end

      def description_args
        { nacrt_id: parameters[:nacrt_id].to_s }
      end

      private

      # Zadnja korisnikova poruka u ovom razgovoru mora biti POSLIJE nacrta i mora biti kratka potvrda.
      def confirmed?(draft)
        last =
          Post
            .where(topic_id: context.topic_id, user_id: user.id, post_type: Post.types[:regular])
            .where("post_number > ?", draft[:after_post_number].to_i)
            .order(post_number: :desc)
            .first
        last.present? && ::RobotMcp::AiForumTools.confirmation?(last.raw)
      end

      def create_post(draft)
        g = user_guardian
        opts = { raw: draft[:raw], skip_validations: false }
        case draft[:vrsta]
        when "tema"
          category = Category.find_by(id: draft[:category_id])
          return error_response("Kategorija više ne postoji.") unless category
          return error_response("Nema prava pisanja u kategoriji.") unless g.can_create_topic_on_category?(category)
          opts.merge!(title: draft[:title], category: category.id)
          opts[:tags] = draft[:tags] if draft[:tags].present? && SiteSetting.tagging_enabled
        when "odgovor"
          topic = Topic.find_by(id: draft[:topic_id])
          return error_response("Tema više ne postoji.") unless topic && g.can_create_post_on_topic?(topic)
          opts[:topic_id] = topic.id
        when "poruka"
          opts.merge!(
            title: draft[:title],
            archetype: Archetype.private_message,
            target_usernames: Array(draft[:recipients]).join(","),
          )
        else
          return error_response("Neispravan nacrt.")
        end

        creator = PostCreator.new(user, opts)
        post = creator.create
        if creator.errors.present? || post.blank?
          return error_response("Objava nije uspjela: #{creator.errors.full_messages.join(", ")}")
        end
        post
      end
    end

    class PrilogProcitaj < ::DiscourseAi::Agents::Tools::Tool
      include Common
      extend Common

      MAX_CHARS = 40_000
      MAX_PDF_PAGES = 60
      MAX_ROWS = 300
      MAX_XML_BYTES = 60.megabytes

      def self.name
        "prilog_procitaj"
      end

      def self.signature
        {
          name: name,
          description:
            "Pročitaj fajl koji je korisnik priložio u ovom razgovoru (PDF, Excel .xlsx, CSV ili tekst). " \
              "Prilog navedi kao upload://... link iz poruke ili po imenu fajla. Za Excel vraća redove kao " \
              "tabelu odvojenu tabovima (najviše #{MAX_ROWS} redova po pozivu; za dalje koristi od_reda).",
          parameters: [
            { name: "prilog", description: "upload://... link ili ime fajla", type: "string", required: true },
            { name: "list", description: "naziv lista u Excelu (podrazumijevano prvi)", type: "string" },
            { name: "od_reda", description: "od kojeg reda čitati Excel/CSV (1 = prvi)", type: "integer" },
          ],
        }
      end

      def invoke
        return error_response("Ovaj alat radi samo u privatnoj poruci s botom.") unless conversation_ok?

        upload = find_upload(parameters[:prilog].to_s.strip)
        return error_response("Prilog nije pronađen u ovom razgovoru.") unless upload

        path = Discourse.store.path_for(upload)
        return error_response("Fajl priloga nije dostupan na serveru.") unless path && File.exist?(path)

        ext = upload.extension.to_s.downcase
        result =
          case ext
          when "pdf"
            read_pdf(path)
          when "xlsx", "xlsm"
            read_xlsx(path)
          when "csv", "txt", "tsv", "md", "json"
            read_text(path, ext)
          else
            return error_response("Ne znam čitati .#{ext}. Podržano: PDF, xlsx, csv, txt.")
          end
        { status: "ok", fajl: upload.original_filename }.merge(result)
      rescue StandardError => e
        Rails.logger.warn("[robot-mcp] prilog_procitaj: #{e.class}: #{e.message}")
        error_response("Fajl nije moguće pročitati (#{e.class.name.demodulize}).")
      end

      def description_args
        { prilog: parameters[:prilog].to_s }
      end

      private

      def topic_upload_ids
        post_ids = Post.where(topic_id: context.topic_id).pluck(:id)
        UploadReference.where(target_type: "Post", target_id: post_ids).pluck(:upload_id)
      end

      def find_upload(value)
        ids = topic_upload_ids
        return nil if ids.empty? || value.blank?
        scope = Upload.where(id: ids)
        if value.start_with?("upload://")
          sha1 = Upload.sha1_from_short_url(value)
          sha1 && scope.find_by(sha1: sha1)
        else
          name = File.basename(value)
          scope.where("LOWER(original_filename) = ?", name.downcase).order(id: :desc).first
        end
      end

      def clip(text)
        text = text.to_s
        return [text, false] if text.length <= MAX_CHARS
        [text[0, MAX_CHARS], true]
      end

      def read_pdf(path)
        require "pdf-reader"
        reader = ::PDF::Reader.new(path)
        pages = reader.pages.first(MAX_PDF_PAGES).each_with_index.map { |p, i| "--- strana #{i + 1} ---\n#{p.text}" }
        text, cut = clip(pages.join("\n"))
        {
          vrsta: "pdf",
          strana_ukupno: reader.page_count,
          sadrzaj: text,
          skraceno: cut || reader.page_count > MAX_PDF_PAGES,
          napomena: text.strip.length < 50 ? "PDF nema teksta (vjerovatno skeniran); ne mogu ga pročitati." : nil,
        }.compact
      end

      def read_text(path, ext)
        from = [parameters[:od_reda].to_i, 1].max
        lines = File.foreach(path, encoding: "bom|utf-8").map(&:chomp)
        chosen = lines[(from - 1), MAX_ROWS] || []
        text, cut = clip(chosen.join("\n"))
        {
          vrsta: ext,
          redova_ukupno: lines.size,
          od_reda: from,
          sadrzaj: text,
          skraceno: cut || from - 1 + chosen.size < lines.size,
        }
      end

      def read_xlsx(path)
        require "zip"
        ::Zip::File.open(path) do |zip|
          sheets = workbook_sheets(zip)
          return { vrsta: "xlsx", sadrzaj: "", napomena: "Excel nema listova." } if sheets.empty?
          wanted = parameters[:list].to_s.strip
          sheet = wanted.present? ? sheets.find { |s| s[:name].casecmp?(wanted) } : sheets.first
          return { vrsta: "xlsx", listovi: sheets.map { |s| s[:name] }, napomena: "List nije pronađen." } unless sheet
          strings = shared_strings(zip)
          entry = zip.find_entry(sheet[:path])
          raise "nema lista" unless entry
          raise "list je prevelik" if entry.size > MAX_XML_BYTES
          from = [parameters[:od_reda].to_i, 1].max
          rows, total = sheet_rows(entry.get_input_stream.read, strings, from)
          text, cut = clip(rows.join("\n"))
          {
            vrsta: "xlsx",
            listovi: sheets.map { |s| s[:name] },
            list: sheet[:name],
            redova_ukupno: total,
            od_reda: from,
            sadrzaj: text,
            skraceno: cut || from - 1 + rows.size < total,
            napomena: "Kolone su odvojene tabom. Datumi mogu biti Excel serijski brojevi (npr. 46000 = 2025-12-09).",
          }
        end
      end

      def workbook_sheets(zip)
        wb = zip.find_entry("xl/workbook.xml")
        rels = zip.find_entry("xl/_rels/workbook.xml.rels")
        return [] unless wb && rels
        rel_doc = ::Nokogiri.XML(rels.get_input_stream.read)
        targets = {}
        rel_doc.xpath("//*[local-name()='Relationship']").each do |r|
          target = r["Target"].to_s
          target = target.start_with?("/") ? target.delete_prefix("/") : "xl/#{target}"
          targets[r["Id"]] = target
        end
        ::Nokogiri
          .XML(wb.get_input_stream.read)
          .xpath("//*[local-name()='sheet']")
          .filter_map do |s|
            rid = s.attributes.values.find { |a| a.name == "id" }&.value
            { name: s["name"].to_s, path: targets[rid] } if targets[rid]
          end
      end

      def shared_strings(zip)
        entry = zip.find_entry("xl/sharedStrings.xml")
        return [] unless entry
        raise "tabela teksta je prevelika" if entry.size > MAX_XML_BYTES
        ::Nokogiri
          .XML(entry.get_input_stream.read)
          .xpath("//*[local-name()='si']")
          .map { |si| si.xpath(".//*[local-name()='t']").map(&:text).join }
      end

      def col_index(ref)
        letters = ref.to_s[/\A[A-Z]+/].to_s
        letters.each_char.reduce(0) { |acc, ch| acc * 26 + (ch.ord - 64) } - 1
      end

      def sheet_rows(xml, strings, from)
        doc = ::Nokogiri.XML(xml)
        rows = doc.xpath("//*[local-name()='sheetData']/*[local-name()='row']")
        total = rows.size
        chosen = rows[(from - 1), MAX_ROWS] || []
        out =
          chosen.map do |row|
            cells = []
            row.xpath("./*[local-name()='c']").each do |c|
              idx = col_index(c["r"])
              idx = cells.size if idx.negative?
              type = c["t"]
              value =
                case type
                when "s"
                  strings[c.at_xpath("./*[local-name()='v']")&.text.to_i]
                when "inlineStr"
                  c.xpath(".//*[local-name()='t']").map(&:text).join
                when "b"
                  c.at_xpath("./*[local-name()='v']")&.text == "1" ? "TRUE" : "FALSE"
                else
                  c.at_xpath("./*[local-name()='v']")&.text
                end
              cells[idx] = value.to_s.tr("\t\n\r", "   ")
            end
            cells.map(&:to_s).join("\t")
          end
        [out, total]
      end
    end

    TOOLS = [ForumNacrt, ForumObjavi, PrilogProcitaj].freeze

    def install!(plugin)
      return false unless defined?(::DiscourseAi) && ::DiscourseAi.respond_to?(:register_tools)
      ::DiscourseAi.register_tools(TOOLS, plugin: plugin)
      true
    end
  end
end
