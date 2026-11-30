# frozen_string_literal: true

module ::RobotMcp
  module Tools
    READ_ONLY = {
      readOnlyHint: true,
      destructiveHint: false,
      idempotentHint: true,
      openWorldHint: false,
    }.freeze
    WRITE = {
      readOnlyHint: false,
      destructiveHint: false,
      idempotentHint: false,
      openWorldHint: false,
    }.freeze
    MAX_READ_LENGTH = 50_000

    DOCUMENT_INSTRUCTIONS = <<~TEXT
      Dokumentuj u IT-Wiki (forum.robot.ba) ono što je urađeno u ovoj sesiji.

      1. Prvo pozovi robot_search da vidiš postoji li već tema za taj server, lokaciju ili sistem.
         Ako postoji, predloži dopunu (robot_reply), inače novu temu (robot_create_topic; bez category_id ide u IT-Wiki).
      2. Piši na bosanskom, jasno, za kolegu iz IT-a koji za godinu dana treba ponoviti ili provjeriti posao.
      3. Obrazac:
         **Ukratko:** 2-3 rečenice šta je urađeno i zašto.
         ## Okruženje
         Serveri, IP adrese, lokacije, verzije.
         ## Šta je urađeno
         Koraci redom, komande i konfiguracije u blokovima koda.
         ## Kako provjeriti / vratiti
         ## Otvorene stavke
         Lista sa [ ] za ono što je ostalo.
      4. NIKAD ne upisuj lozinke, ključeve, tokene ni connection stringove sa lozinkom.
         Na mjestu vrijednosti ostavi prazno mjesto za trezor: [vault ask="kratak naziv"],
         npr. "lozinka: [vault ask=\"Router Mostar admin\"]". Naziv mora biti jedinstven u objavi.
         Nakon objave korisnik klikne "Upiši lozinku" i sam je upiše; ti je nikad ne saznaješ.
         Ako lozinku treba upisati kolega: from="korisnickoime" (ili grupa); ko je još treba vidjeti: to="ime1,grupa".
      5. Prije objave pozovi robot_check_secrets, pa korisniku pokaži cijeli nacrt i gdje ide
         (nova tema sa naslovom ili dopuna postojeće). Objavi tek kad korisnik potvrdi.
      6. Korisnička imena ne piši sa @ (to šalje obavijesti i poziva AI botove), osim ako korisnik to izričito traži.
      7. Kad postovi koje čitaš imaju slike (polje images) bitne za posao, npr. screenshot greške ili šemu, pročitaj ih sa robot_read_image.
    TEXT

    REPORT_INSTRUCTIONS = <<~TEXT
      Javi na forum (forum.robot.ba) napredak rada iz ove sesije, kao odgovor u temu koja je dodijeljena korisniku.

      1. Vrsta odgovora. Ako je korisnik nije rekao, pitaj ga koju želi:
         - Status: dokle se stiglo
         - Urađeno: šta je završeno i kako provjeriti
         - Sljedeći koraci: plan, šta slijedi i šta je potrebno
         - Pitanje: šta treba od podnosioca ili kolege
         "Objavi status" znači Status, "pitaj na forumu" znači Pitanje.
      2. Tema. Pozovi robot_my_tasks, po potrebi sa ključnim riječima iz posla. Teme sa recently_reported=true su one u koje
         je korisnik zadnje javljao. Ako se jedna jasno poklapa sa poslom, predloži nju, inače ponudi 3-5 najbližih i pitaj.
         Ne pamti broj teme u svojoj memoriji ni u CLAUDE.md: dodjele se mijenjaju, uvijek ih provjeri kroz robot_my_tasks.
      3. Pozovi robot_task_context da vidiš zadatak (prvi post) i dokle se stiglo (zadnji odgovori).
         Kad post ima slike (polje images) bitne za zadatak, npr. screenshot greške, pročitaj ih sa robot_read_image.
      4. Napiši kratak odgovor na bosanskom, prilagođen vrsti:
         - Status: **Status:** jedna rečenica, **Urađeno:** lista, **Sljedeće:** lista
         - Urađeno: šta je završeno i kako se provjerava
         - Sljedeći koraci: koraci redom i šta je za njih potrebno
         - Pitanje: jasno pitanje i kontekst u 1-2 rečenice
      5. NIKAD ne upisuj lozinke, ključeve ni tokene. Kad je potrebna lozinka (i kad je tražiš od podnosioca ili kolege),
         ostavi prazno mjesto za trezor: [vault ask="kratak naziv" from="korisnickoime"]; ta osoba klikne
         "Upiši lozinku" i upiše je, a vidi je autor objave, ona osoba i administratori trezora.
         Korisnike spominji sa @ samo ako korisnik želi da ih obavijesti; AI botove nikad.
      6. Pozovi robot_check_secrets, pokaži korisniku nacrt i temu, a objavi (robot_task_reply) tek kad potvrdi.
         Ako robot_task_reply javi da tema više nije dodijeljena korisniku, reci mu kome je dodijeljena i ponudi njegove trenutne zadatke.
      7. Poslije objave pokaži korisniku erp_time_url iz rezultata: tu upisuje utrošeno vrijeme u ERP
         (forma može i označiti post kao rješenje).
      8. Temu označi riješenom (robot_task_solve) SAMO kad korisnik to izričito kaže.
         Zatvaranje (robot_task_close) i prebacivanje kolegi (robot_task_reassign) radi tek kad korisnik potvrdi
         tačno tu temu i tu radnju; tek tada pozovi alat sa confirmed=true.
    TEXT

    CLEANUP_INSTRUCTIONS = <<~TEXT
      Pomozi korisniku da očisti stare obaveze na forumu (forum.robot.ba).

      1. Pozovi robot_my_tasks sa sort="oldest" i inactive_days (npr. 60), po potrebi više puta.
      2. Grupiši teme i za svaku predloži jednu radnju:
         - Riješeno: zadnji post kaže da radi ili je posao očito završen → označiti riješenom ili zatvoriti
         - Čeka korisnika: zadnji je pisao neko iz IT-a → zatvoriti uz kratku napomenu da otvore novu temu ako problem postoji
         - Čeka IT: zadnji je pisao korisnik (waiting_on_it=true) → NE zatvarati; uraditi ili prebaciti kolegi
         - Nije moje: predložiti kolegu iz IT-a
         Kad nije jasno, pozovi robot_task_context za tu temu.
      3. Pokaži prijedlog kao listu (tema, link, radnja) u grupama od najviše 15 tema.
      4. Ništa ne mijenjaj dok korisnik ne potvrdi. Korisnik može potvrditi sve, dio ("sve osim 3 i 7") ili ništa.
      5. Za potvrđene teme pozovi robot_task_solve, robot_task_close ili robot_task_reassign sa confirmed=true,
         jednu po jednu, i na kraju javi šta je urađeno, a šta nije uspjelo i zašto.
      6. Napomene pri zatvaranju piši kratko i ljubazno, bez lozinki, i bez @ spominjanja.
    TEXT

    IMAGE_HINT =
      "Uz svaki post vraća images (slike: upload, filename, width, height) i attachments (ostali prilozi, samo metapodaci). " \
        "Kad su slike bitne za zadatak (greška, screenshot), pročitaj ih sa robot_read_image."

    REPORT_KINDS = %w[status uradjeno sljedeci_koraci pitanje].freeze
    ACTION_FIELD = "robot_mcp_action"
    REPORTED_FIELD = "robot_mcp_report"
    RECENT_REPORT_DAYS = 30

    module_function

    def register!(plugin)
      plugin.register_mcp_tool(
        "robot_search",
        title: "Pretraga IT dokumentacije",
        description:
          "Pretražuje forum (sve teme koje prijavljeni korisnik vidi, bez privatnih poruka). Vraća teme sa kratkim izvodom. " \
            "Koristi prije pisanja da nađeš postojeću temu, i kad korisnik traži lozinku: lozinke su u trezoru, " \
            "pa traži po nazivu lozinke ili sistema i vrati link na objavu (kartica 🔒 naziv).",
        implementation: Search,
        input_schema:
          object_schema(
            {
              query: {
                type: "string",
                minLength: 1,
                maxLength: 500,
              },
              max_results: {
                type: "integer",
                minimum: 1,
                maximum: 20,
              },
            },
            required: %w[query],
          ),
        output_schema: Search::OUTPUT_SCHEMA,
        required_scopes: Search::REQUIRED_SCOPES,
        annotations: READ_ONLY,
      )

      plugin.register_mcp_tool(
        "robot_read_topic",
        title: "Čitanje teme",
        description:
          "Čita postove teme koju prijavljeni korisnik vidi na forumu (bez privatnih poruka). #{IMAGE_HINT}",
        implementation: ReadTopic,
        input_schema:
          object_schema(
            {
              topic_id: {
                type: "integer",
                minimum: 1,
              },
              max_posts: {
                type: "integer",
                minimum: 1,
                maximum: 100,
              },
            },
            required: %w[topic_id],
          ),
        output_schema: ReadTopic::OUTPUT_SCHEMA,
        required_scopes: ReadTopic::REQUIRED_SCOPES,
        annotations: READ_ONLY,
      )

      plugin.register_mcp_tool(
        "robot_read_image",
        title: "Čitanje slike iz posta",
        description:
          "Vraća sliku (png, jpg, gif, webp) iz posta koji prijavljeni korisnik vidi, da je možeš pogledati " \
            "(npr. screenshot greške u tasku). upload je vrijednost iz polja images (\"upload://….png\") ili /uploads/… URL sa foruma; " \
            "post_id je opcion. Velike slike se umanjuju na najviše 1568 px. Ostali prilozi (pdf, xlsx) se ne čitaju.",
        implementation: ReadImage,
        input_schema:
          object_schema(
            {
              upload: {
                type: "string",
                minLength: 3,
                maxLength: 1000,
              },
              post_id: {
                type: "integer",
                minimum: 1,
              },
            },
            required: %w[upload],
          ),
        required_scopes: ReadImage::REQUIRED_SCOPES,
        annotations: READ_ONLY,
      )

      plugin.register_mcp_tool(
        "robot_team_tasks",
        title: "Obaveze IT tima",
        description:
          "Pregled (samo čitanje) otvorenih, neriješenih tema dodijeljenih bilo kome iz IT tima, " \
            "i nedodijeljenih tema u kategorijama iz postavke robot_mcp_team_task_categories. Jedan red po temi, " \
            "kao robot_my_tasks, uz assigned_to. Filteri: username (samo dodjele tog kolege), keywords, " \
            "waiting_on_it (true = zadnji je pisao neko izvan IT tima), inactive_days, sort. Ništa ne mijenja.",
        implementation: TeamTasks,
        input_schema:
          object_schema(
            {
              username: {
                type: "string",
                minLength: 2,
                maxLength: 60,
              },
              keywords: {
                type: "string",
                maxLength: 200,
              },
              waiting_on_it: {
                type: "boolean",
              },
              inactive_days: {
                type: "integer",
                minimum: 1,
                maximum: 3650,
              },
              include_unassigned: {
                type: "boolean",
              },
              sort: {
                type: "string",
                enum: %w[recent oldest],
              },
              max_results: {
                type: "integer",
                minimum: 1,
                maximum: 50,
              },
            },
          ),
        output_schema: TeamTasks::OUTPUT_SCHEMA,
        required_scopes: TeamTasks::REQUIRED_SCOPES,
        annotations: READ_ONLY,
      )

      plugin.register_mcp_tool(
        "robot_check_secrets",
        title: "Provjera tajnih podataka",
        description:
          "Provjerava nacrt prije objave: traži lozinke, ključeve i tokene. Vraća vrstu i red nalaza, nikad samu vrijednost.",
        implementation: CheckSecrets,
        input_schema:
          object_schema(
            { text: { type: "string", minLength: 1, maxLength: 60_000 } },
            required: %w[text],
          ),
        output_schema: CheckSecrets::OUTPUT_SCHEMA,
        required_scopes: CheckSecrets::REQUIRED_SCOPES,
        annotations: READ_ONLY,
      )

      plugin.register_mcp_tool(
        "robot_create_topic",
        title: "Nova tema na forumu",
        description:
          "Objavljuje novu temu kao prijavljeni korisnik u kategoriji u kojoj on smije otvarati teme " \
            "(bez category_id ide u IT-Wiki). Pozovi tek kad korisnik potvrdi nacrt i kategoriju. " \
            "Tekst sa lozinkama, ključevima ili tokenima biće odbijen.",
        implementation: CreateTopic,
        input_schema:
          object_schema(
            {
              title: {
                type: "string",
                minLength: 5,
                maxLength: 255,
              },
              raw: {
                type: "string",
                minLength: 20,
                maxLength: 30_000,
              },
              category_id: {
                type: "integer",
                minimum: 1,
              },
              tags: {
                type: "array",
                items: {
                  type: "string",
                },
                maxItems: 5,
              },
            },
            required: %w[title raw],
          ),
        output_schema: CreateWikiTopic::OUTPUT_SCHEMA,
        required_scopes: CreateWikiTopic::REQUIRED_SCOPES,
        annotations: WRITE,
        risk: :write,
      )

      plugin.register_mcp_tool(
        "robot_reply",
        title: "Odgovor u temu",
        description:
          "Dodaje odgovor u bilo koju temu u kojoj prijavljeni korisnik smije odgovarati (bez privatnih poruka). " \
            "Pozovi tek kad korisnik potvrdi nacrt i temu. Tekst sa lozinkama, ključevima ili tokenima biće odbijen.",
        implementation: Reply,
        input_schema:
          object_schema(
            {
              topic_id: {
                type: "integer",
                minimum: 1,
              },
              raw: {
                type: "string",
                minLength: 2,
                maxLength: 30_000,
              },
              reply_to_post_number: {
                type: "integer",
                minimum: 1,
              },
            },
            required: %w[topic_id raw],
          ),
        output_schema: WikiReply::OUTPUT_SCHEMA,
        required_scopes: WikiReply::REQUIRED_SCOPES,
        annotations: WRITE,
        risk: :write,
      )

      plugin.register_mcp_tool(
        "robot_wiki_create_topic",
        title: "Nova tema u IT-Wiki",
        description:
          "Objavljuje novu temu u IT-Wiki kao prijavljeni korisnik. Pozovi tek kad korisnik potvrdi nacrt. " \
            "Tekst sa lozinkama, ključevima ili tokenima biće odbijen.",
        implementation: CreateWikiTopic,
        input_schema:
          object_schema(
            {
              title: {
                type: "string",
                minLength: 5,
                maxLength: 255,
              },
              raw: {
                type: "string",
                minLength: 20,
                maxLength: 30_000,
              },
              tags: {
                type: "array",
                items: {
                  type: "string",
                },
                maxItems: 5,
              },
            },
            required: %w[title raw],
          ),
        output_schema: CreateWikiTopic::OUTPUT_SCHEMA,
        required_scopes: CreateWikiTopic::REQUIRED_SCOPES,
        annotations: WRITE,
        risk: :write,
      )

      plugin.register_mcp_tool(
        "robot_wiki_reply",
        title: "Dopuna teme u IT-Wiki",
        description:
          "Dodaje odgovor (dopunu dokumentacije) u postojeću temu u IT-Wiki kao prijavljeni korisnik. " \
            "Pozovi tek kad korisnik potvrdi nacrt. Tekst sa lozinkama, ključevima ili tokenima biće odbijen.",
        implementation: WikiReply,
        input_schema:
          object_schema(
            {
              topic_id: {
                type: "integer",
                minimum: 1,
              },
              raw: {
                type: "string",
                minLength: 20,
                maxLength: 30_000,
              },
            },
            required: %w[topic_id raw],
          ),
        output_schema: WikiReply::OUTPUT_SCHEMA,
        required_scopes: WikiReply::REQUIRED_SCOPES,
        annotations: WRITE,
        risk: :write,
      )

      plugin.register_mcp_tool(
        "robot_my_tasks",
        title: "Moje obaveze",
        description:
          "Otvorene, neriješene teme dodijeljene prijavljenom korisniku (isto kao /latest?assigned=<korisnik>&solved=no&status=open). " \
            "Jedan red po temi. Teme u koje je korisnik zadnje javljao (recently_reported) su na vrhu. " \
            "Ključne riječi iz posla suzavaju listu. Za čišćenje starih obaveza: sort=\"oldest\" i inactive_days. " \
            "waiting_on_it=true znači da je zadnji pisao neko izvan IT tima (čeka se odgovor IT-a).",
        implementation: MyTasks,
        input_schema:
          object_schema(
            {
              keywords: {
                type: "string",
                maxLength: 200,
              },
              max_results: {
                type: "integer",
                minimum: 1,
                maximum: 30,
              },
              sort: {
                type: "string",
                enum: %w[relevant oldest],
              },
              inactive_days: {
                type: "integer",
                minimum: 1,
                maximum: 3650,
              },
            },
          ),
        output_schema: MyTasks::OUTPUT_SCHEMA,
        required_scopes: MyTasks::REQUIRED_SCOPES,
        annotations: READ_ONLY,
      )

      plugin.register_mcp_tool(
        "robot_task_context",
        title: "Kontekst zadatka",
        description:
          "Za temu dodijeljenu prijavljenom korisniku vraća prvi post (zadatak) i zadnjih nekoliko odgovora (dokle se stiglo). " \
            "#{IMAGE_HINT}",
        implementation: TaskContext,
        input_schema:
          object_schema(
            {
              topic_id: {
                type: "integer",
                minimum: 1,
              },
              last_posts: {
                type: "integer",
                minimum: 0,
                maximum: 20,
              },
            },
            required: %w[topic_id],
          ),
        output_schema: TaskContext::OUTPUT_SCHEMA,
        required_scopes: TaskContext::REQUIRED_SCOPES,
        annotations: READ_ONLY,
      )

      plugin.register_mcp_tool(
        "robot_task_reply",
        title: "Javi u dodijeljenu temu",
        description:
          "Objavljuje odgovor u temu koja je TRENUTNO dodijeljena prijavljenom korisniku (dodjela se provjerava pri objavi). " \
            "Pozovi tek kad korisnik potvrdi nacrt i vrstu odgovora. Za zatvorenu ili riješenu temu traži confirm_closed=true " \
            "nakon što korisnik potvrdi. Tekst sa lozinkama, ključevima ili tokenima biće odbijen.",
        implementation: TaskReply,
        input_schema:
          object_schema(
            {
              topic_id: {
                type: "integer",
                minimum: 1,
              },
              kind: {
                type: "string",
                enum: REPORT_KINDS,
              },
              raw: {
                type: "string",
                minLength: 10,
                maxLength: 30_000,
              },
              confirm_closed: {
                type: "boolean",
              },
            },
            required: %w[topic_id kind raw],
          ),
        output_schema: TaskReply::OUTPUT_SCHEMA,
        required_scopes: TaskReply::REQUIRED_SCOPES,
        annotations: WRITE,
        risk: :write,
      )

      plugin.register_mcp_tool(
        "robot_task_solve",
        title: "Označi riješeno",
        description:
          "Označava post kao rješenje (solved) u temi koja je TRENUTNO dodijeljena prijavljenom korisniku. " \
            "Pozovi SAMO kad korisnik izričito kaže da je tema riješena. Bez post_number uzima zadnji post korisnika u temi. " \
            "Vraća i erp_time_url za upis utrošenog vremena.",
        implementation: TaskSolve,
        input_schema:
          object_schema(
            {
              topic_id: {
                type: "integer",
                minimum: 1,
              },
              post_number: {
                type: "integer",
                minimum: 2,
              },
            },
            required: %w[topic_id],
          ),
        output_schema: TaskSolve::OUTPUT_SCHEMA,
        required_scopes: TaskSolve::REQUIRED_SCOPES,
        annotations: WRITE,
        risk: :write,
      )

      plugin.register_mcp_tool(
        "robot_task_close",
        title: "Zatvori temu",
        description:
          "Zatvara temu koja je TRENUTNO dodijeljena prijavljenom korisniku, po želji uz kratku napomenu (raw). " \
            "Pozovi tek kad korisnik potvrdi tačno ovu temu, i tada pošalji confirmed=true. " \
            "Napomena sa lozinkama, ključevima ili tokenima biće odbijena.",
        implementation: TaskClose,
        input_schema:
          object_schema(
            {
              topic_id: {
                type: "integer",
                minimum: 1,
              },
              raw: {
                type: "string",
                minLength: 10,
                maxLength: 5_000,
              },
              confirmed: {
                type: "boolean",
              },
            },
            required: %w[topic_id confirmed],
          ),
        output_schema: TaskClose::OUTPUT_SCHEMA,
        required_scopes: TaskClose::REQUIRED_SCOPES,
        annotations: WRITE,
        risk: :write,
      )

      plugin.register_mcp_tool(
        "robot_task_reassign",
        title: "Prebaci temu kolegi",
        description:
          "Prebacuje temu koja je TRENUTNO dodijeljena prijavljenom korisniku na kolegu iz IT tima (username), " \
            "po želji uz kratku napomenu (raw). Pozovi tek kad korisnik potvrdi temu i kolegu, i tada pošalji confirmed=true. " \
            "Napomena sa lozinkama, ključevima ili tokenima biće odbijena.",
        implementation: TaskReassign,
        input_schema:
          object_schema(
            {
              topic_id: {
                type: "integer",
                minimum: 1,
              },
              username: {
                type: "string",
                minLength: 2,
                maxLength: 60,
              },
              raw: {
                type: "string",
                minLength: 10,
                maxLength: 5_000,
              },
              confirmed: {
                type: "boolean",
              },
            },
            required: %w[topic_id username confirmed],
          ),
        output_schema: TaskReassign::OUTPUT_SCHEMA,
        required_scopes: TaskReassign::REQUIRED_SCOPES,
        annotations: WRITE,
        risk: :write,
      )

      plugin.register_mcp_prompt(
        "robot.ocisti",
        title: "Očisti stare obaveze",
        description:
          "Upute za pregled starih dodijeljenih tema i prijedlog šta zatvoriti, riješiti ili prebaciti.",
        implementation: CleanupPrompt,
        input_schema: object_schema({ opis: { type: "string", maxLength: 1000 } }),
        required_scopes: CleanupPrompt::REQUIRED_SCOPES,
        annotations: READ_ONLY,
      )

      plugin.register_mcp_prompt(
        "robot.javi",
        title: "Javi ovo na forum",
        description:
          "Upute za javljanje napretka (status, urađeno, sljedeći koraci, pitanje) u temu dodijeljenu korisniku.",
        implementation: ReportPrompt,
        input_schema: object_schema({ opis: { type: "string", maxLength: 1000 } }),
        required_scopes: ReportPrompt::REQUIRED_SCOPES,
        annotations: READ_ONLY,
      )

      plugin.register_mcp_prompt(
        "robot.dokumentuj",
        title: "Dokumentuj u IT-Wiki",
        description: "Upute za pisanje dokumentacije o urađenom poslu u IT-Wiki, bez lozinki.",
        implementation: DocumentPrompt,
        input_schema: object_schema({ opis: { type: "string", maxLength: 1000 } }),
        required_scopes: DocumentPrompt::REQUIRED_SCOPES,
        annotations: READ_ONLY,
      )
    end

    def object_schema(properties, required: [])
      { type: "object", properties: properties, required: required, additionalProperties: false }
    end

    def wiki_category_id
      SiteSetting.robot_mcp_wiki_category_id.to_i
    end

    # nil = no category limit: everything the logged-in user can see on the forum (Guardian decides).
    def read_category_ids
      ids = SiteSetting.robot_mcp_read_categories.to_s.split("|").map(&:to_i) - [0]
      return nil if ids.empty?
      (ids + [wiki_category_id]).uniq - [0]
    end

    def ensure_member!(request_context)
      user = request_context.user
      if user.blank? || !user.in_any_groups?(SiteSetting.robot_mcp_allowed_groups_map)
        raise DiscourseMcp::ToolError, "Ovaj alat je dostupan samo članovima IT tima."
      end
      user
    end

    def find_topic!(topic_id, request_context, category_ids)
      topic = ::Topic.find_by(id: topic_id)
      if topic.blank? || topic.private_message? ||
           (category_ids && !category_ids.include?(topic.category_id)) ||
           !request_context.guardian.can_see?(topic)
        raise DiscourseMcp::ToolError, "Tema nije pronađena ili nije u dozvoljenoj kategoriji."
      end
      topic
    end

    def create_post!(user, **attributes)
      creator = PostCreator.new(user, **attributes)
      post = creator.create
      if creator.errors.present? || post.blank? || !post.persisted?
        raise DiscourseMcp::ToolError,
              creator.errors.full_messages.join(", ").presence || "Objava nije uspjela."
      end
      post
    end

    def result(value)
      DiscourseMcp::ToolHelpers.text_and_structured(value)
    end

    def my_open_tasks(user)
      TopicQuery
        .new(user, assigned: user.username, solved: "no", status: "open", per_page: 1000)
        .list_latest
        .topics
    end

    def assigned_to?(topic, user)
      Assignment.where(
        active: true,
        topic_id: topic.id,
        assigned_to_type: "User",
        assigned_to_id: user.id,
      ).exists?
    end

    def assignees(topic)
      Assignment
        .where(active: true, topic_id: topic.id)
        .map { |a| a.assigned_to.try(:username) || a.assigned_to.try(:name) }
        .compact
        .uniq
    end

    # The assignment is the filter: categories don't matter, only who the topic is assigned to now.
    def find_assigned_topic!(topic_id, request_context)
      user = request_context.user
      topic = ::Topic.find_by(id: topic_id)
      if topic.blank? || !request_context.guardian.can_see?(topic)
        raise DiscourseMcp::ToolError, "Tema ##{topic_id} nije pronađena."
      end
      if !assigned_to?(topic, user)
        others = assignees(topic)
        message =
          if others.present?
            "Tema ##{topic.id} više nije dodijeljena tebi, sada je dodijeljena: #{others.join(", ")}."
          else
            "Tema ##{topic.id} nije dodijeljena tebi (trenutno nije dodijeljena nikome)."
          end
        raise DiscourseMcp::ToolError,
              "#{message} Ponudi korisniku njegove trenutne zadatke (robot_my_tasks)."
      end
      topic
    end

    def solved?(topic)
      DB.query_single(
        "SELECT 1 FROM discourse_solved_solved_topics WHERE topic_id = ? LIMIT 1",
        topic.id,
      ).present?
    end

    def ensure_confirmed!(arguments, what)
      return if arguments["confirmed"] == true
      raise DiscourseMcp::ToolError,
            "#{what} traži potvrdu korisnika. Pokaži korisniku temu i radnju, pa pozovi ponovo sa confirmed=true tek kad potvrdi."
    end

    def it_member?(user)
      user.present? && user.in_any_groups?(SiteSetting.robot_mcp_allowed_groups_map)
    end

    def erp_time_url(post, user)
      base = SiteSetting.robot_mcp_erp_task_url.to_s.strip
      return nil if base.blank? || post.blank?
      query = {
        url: Discourse.base_url,
        user: user.username,
        topicId: post.topic_id,
        postId: post.id,
        postNumber: post.post_number,
      }.to_query
      "#{base}#{base.include?("?") ? "&" : "?"}#{query}"
    end

    def create_note!(user, topic, raw, action)
      return nil if raw.blank?
      SecretScanner.ensure_clean!(raw)
      post = create_post!(user, topic_id: topic.id, raw: raw)
      post.custom_fields[ACTION_FIELD] = action
      post.save_custom_fields
      post
    end

    def truncate(text, limit)
      text.length > limit ? "#{text[0, limit]}\n[… skraćeno]" : text
    end

    # Uploads referenced by the post, split into images (readable with robot_read_image)
    # and other attachments (metadata only). Expects posts loaded with includes(:uploads).
    def post_files(post)
      uploads = post.uploads.to_a.uniq(&:id)
      images, others = uploads.partition { |upload| ReadImage.mime_type(upload) }
      {
        images:
          images.map do |upload|
            {
              upload: upload.short_url,
              filename: upload.original_filename,
              width: upload.width,
              height: upload.height,
            }
          end,
        attachments:
          others.map do |upload|
            {
              upload: upload.short_url,
              filename: upload.original_filename,
              filesize: upload.filesize,
            }
          end,
      }
    end

    def keyword_words(keywords)
      keywords.to_s.downcase.scan(/[\p{L}\p{N}_.-]{3,}/).uniq
    end

    def keyword_scores(topics, words)
      return {} if words.blank?
      first_posts = Post.where(topic_id: topics.map(&:id), post_number: 1).pluck(:topic_id, :raw).to_h
      topics.to_h do |topic|
        haystack = "#{topic.title} #{first_posts[topic.id]}".downcase
        [topic.id, words.count { |word| haystack.include?(word) }]
      end
    end

    def last_posters(topics)
      User.where(id: topics.map(&:last_post_user_id).compact.uniq).index_by(&:id)
    end

    module Search
      REQUIRED_SCOPES = [DiscourseMcp::Scopes::CONTENT_READ].freeze
      OUTPUT_SCHEMA =
        DiscourseMcp::OutputSchema.object(results: DiscourseMcp::OutputSchema::OBJECT_ARRAY)

      def self.call(arguments:, request_context:)
        Tools.ensure_member!(request_context)
        category_ids = Tools.read_category_ids
        limit = arguments.fetch("max_results", 10).to_i
        query = arguments.fetch("query").to_s
        if category_ids
          query = "#{query} categories:#{category_ids.map { |id| "=#{id}" }.join(",")}"
        end
        results =
          ::Search.execute(
            query,
            guardian: request_context.guardian,
            type_filter: "topic",
            search_type: :full_page,
            exclude_private_messages: true,
          )
        posts =
          results
            .posts
            .select { |post| category_ids.nil? || category_ids.include?(post.topic&.category_id) }
            .uniq(&:topic_id)
            .first(limit)
        Tools.result(
          results:
            posts.map do |post|
              {
                topic_id: post.topic_id,
                post_number: post.post_number,
                title: post.topic.title,
                category: post.topic.category&.name,
                url: post.full_url,
                excerpt: PrettyText.excerpt(post.cooked, 300, strip_links: true),
              }
            end,
        )
      end
    end

    module ReadTopic
      REQUIRED_SCOPES = [DiscourseMcp::Scopes::CONTENT_READ].freeze
      OUTPUT_SCHEMA =
        DiscourseMcp::OutputSchema.object(
          topic: DiscourseMcp::OutputSchema::OBJECT,
          posts: DiscourseMcp::OutputSchema::OBJECT_ARRAY,
          truncated: DiscourseMcp::OutputSchema::BOOLEAN,
        )

      def self.call(arguments:, request_context:)
        Tools.ensure_member!(request_context)
        topic =
          Tools.find_topic!(arguments.fetch("topic_id"), request_context, Tools.read_category_ids)
        posts =
          topic
            .posts
            .secured(request_context.guardian)
            .where(deleted_at: nil)
            .includes(:uploads)
            .order(:post_number)
            .limit(arguments.fetch("max_posts", 50).to_i)
        length = 0
        truncated = false
        rows =
          posts.filter_map do |post|
            next if truncated
            length += post.raw.length
            if length > MAX_READ_LENGTH
              truncated = true
              next
            end
            {
              post_id: post.id,
              post_number: post.post_number,
              username: post.username,
              created_at: post.created_at.iso8601,
              raw: post.raw,
              **Tools.post_files(post),
            }
          end
        Tools.result(
          topic: {
            id: topic.id,
            title: topic.title,
            category: topic.category&.name,
            url: topic.url,
            posts_count: topic.posts_count,
          },
          posts: rows,
          truncated: truncated,
        )
      end
    end

    module ReadImage
      REQUIRED_SCOPES = [DiscourseMcp::Scopes::CONTENT_READ].freeze
      MIME_TYPES = {
        "png" => "image/png",
        "jpg" => "image/jpeg",
        "jpeg" => "image/jpeg",
        "gif" => "image/gif",
        "webp" => "image/webp",
      }.freeze
      PRIVATE_MESSAGES_READ = "mcp:private-messages:read"
      # Longest side Claude uses at full detail; larger images are downsized to this.
      MAX_SIDE = 1568
      # Discourse caps the whole MCP response (mcp_max_response_bytes, 5 MB by default) and base64
      # adds a third, so the image itself stays well under that.
      MAX_IMAGE_BYTES = 3_500_000
      # Originals above this are refused before anything is downloaded or resized.
      MAX_ORIGINAL_BYTES = 20 * 1024 * 1024
      RATE_LIMIT = 30
      RATE_LIMIT_SECONDS = 60
      CANDIDATE_POSTS = 50

      def self.mime_type(upload)
        MIME_TYPES[upload.extension.to_s.downcase.delete_prefix(".")]
      end

      def self.call(arguments:, request_context:)
        user = Tools.ensure_member!(request_context)
        rate_limit!(user)

        upload = find_upload(arguments.fetch("upload"))
        post = upload && visible_post(upload, arguments["post_id"], request_context)
        if post.blank?
          raise DiscourseMcp::ToolError,
                "Slika nije pronađena u postu koji smiješ vidjeti. Koristi vrijednost upload iz polja images " \
                  "(robot_read_topic ili robot_task_context) i, ako ga znaš, post_id."
        end

        mime = mime_type(upload)
        if mime.nil?
          raise DiscourseMcp::ToolError,
                "Fajl #{upload.original_filename} nije slika; ovaj alat čita samo slike (png, jpg, gif, webp)."
        end
        if upload.filesize.to_i > MAX_ORIGINAL_BYTES
          raise DiscourseMcp::ToolError,
                "Slika #{upload.original_filename} je prevelika (#{upload.human_filesize}); " \
                  "alat čita slike do #{MAX_ORIGINAL_BYTES / 1.megabyte} MB."
        end

        data, width, height, mime, resized = image_data(upload, mime)
        meta = {
          filename: upload.original_filename,
          upload: upload.short_url,
          mime_type: mime,
          width: width,
          height: height,
          filesize: data.bytesize,
          original_width: upload.width,
          original_height: upload.height,
          original_filesize: upload.filesize,
          resized: resized,
          post_id: post.id,
          post_url: post.full_url,
        }
        result = {
          content: [
            { type: "text", text: JSON.generate(meta) },
            { type: "image", data: Base64.strict_encode64(data), mimeType: mime },
          ],
          structuredContent: meta,
          isError: false,
        }
        if !request_context.result_fits?(result)
          raise DiscourseMcp::ToolError,
                "Slika #{upload.original_filename} (#{data.bytesize / 1024} KB) je prevelika za odgovor MCP servera."
        end
        result
      end

      def self.rate_limit!(user)
        RateLimiter.new(
          user,
          "robot_mcp_read_image",
          RATE_LIMIT,
          RATE_LIMIT_SECONDS,
          apply_limit_to_staff: true,
        ).performed!
      rescue RateLimiter::LimitExceeded => e
        raise DiscourseMcp::ToolError,
              "Previše slika u kratkom vremenu (najviše #{RATE_LIMIT} u minuti). Pokušaj ponovo za #{e.available_in} s."
      end

      # "upload://<base62>.png" (as in the post raw), "/uploads/short-url/<base62>.png",
      # or an original upload URL from the forum (/uploads/…/original/…, /secure-uploads/…, full URL).
      def self.find_upload(reference)
        reference = reference.to_s.strip
        sha1 =
          if reference.start_with?("upload://")
            Upload.sha1_from_short_url(reference)
          elsif reference.include?("/uploads/short-url/")
            Upload.sha1_from_short_path(reference)
          elsif reference.match?(/\A[a-zA-Z0-9]+(\.[a-zA-Z0-9]+)?\z/)
            Upload.sha1_from_short_url(reference)
          end
        return Upload.find_by(sha1: sha1) if sha1.present?
        Upload.get_from_url(reference) if reference.include?("/")
      end

      # A live post referencing the upload that the user may see: not deleted, topic not deleted,
      # inside robot_mcp_read_categories when that is set, and a private message only with the
      # mcp:private-messages:read scope. With post_id it must be exactly that post.
      def self.visible_post(upload, post_id, request_context)
        guardian = request_context.guardian
        return nil if upload.secure? && !guardian.can_see_upload?(upload)

        category_ids = Tools.read_category_ids
        private_messages = request_context.has_scopes?(PRIVATE_MESSAGES_READ)
        posts =
          Post
            .joins(:upload_references)
            .where(upload_references: { upload_id: upload.id })
            .where(deleted_at: nil)
            .includes(:topic)
            .order(:id)
        posts = posts.where(id: post_id.to_i) if post_id.present?
        posts
          .limit(CANDIDATE_POSTS)
          .find do |post|
            topic = post.topic
            next false if topic.blank? || topic.deleted_at.present?
            if topic.private_message?
              next false if !private_messages
            elsif category_ids && !category_ids.include?(topic.category_id)
              next false
            end
            guardian.can_see?(post)
          end
      end

      # Returns [bytes, width, height, mime, resized]. Small images go out as they are; anything
      # larger than MAX_SIDE or MAX_IMAGE_BYTES is downsized through OptimizedImage (cached thumbnail).
      def self.image_data(upload, mime)
        width = upload.width.to_i
        height = upload.height.to_i
        small_enough = upload.filesize.to_i <= MAX_IMAGE_BYTES
        if small_enough && (width.zero? || height.zero? || [width, height].max <= MAX_SIDE)
          return read_file(upload, upload), width, height, mime, false
        end
        if width.zero? || height.zero?
          raise DiscourseMcp::ToolError,
                "Slika #{upload.original_filename} (#{upload.human_filesize}) je prevelika, a dimenzije nisu poznate pa se ne može umanjiti."
        end

        scale = [MAX_SIDE.to_f / [width, height].max, 1.0].min
        target_width = [(width * scale).round, 1].max
        target_height = [(height * scale).round, 1].max
        optimized = OptimizedImage.create_for(upload, target_width, target_height)
        if optimized.blank?
          raise DiscourseMcp::ToolError,
                "Slika #{upload.original_filename} (#{upload.human_filesize}, #{width}x#{height}) je prevelika i nije je bilo moguće umanjiti."
        end
        data = read_file(optimized, upload)
        if data.bytesize > MAX_IMAGE_BYTES
          raise DiscourseMcp::ToolError,
                "Slika #{upload.original_filename} je i umanjena prevelika (#{data.bytesize / 1024} KB)."
        end
        optimized_mime = MIME_TYPES[optimized.extension.to_s.downcase.delete_prefix(".")] || mime
        [data, optimized.width, optimized.height, optimized_mime, true]
      end

      # Discourse.store handles the local store and S3 (secure uploads through a signed URL).
      def self.read_file(object, upload)
        path = Discourse.store.download(object)
        if path.blank? || !File.file?(path)
          raise DiscourseMcp::ToolError,
                "Fajl slike #{upload.original_filename} nije dostupan na serveru."
        end
        if File.size(path) > MAX_ORIGINAL_BYTES
          raise DiscourseMcp::ToolError, "Slika #{upload.original_filename} je prevelika."
        end
        File.binread(path)
      end
    end

    module TeamTasks
      REQUIRED_SCOPES = [DiscourseMcp::Scopes::CONTENT_READ].freeze
      OUTPUT_SCHEMA =
        DiscourseMcp::OutputSchema.object(
          tasks: DiscourseMcp::OutputSchema::OBJECT_ARRAY,
          total_open: DiscourseMcp::OutputSchema::INTEGER,
          matching: DiscourseMcp::OutputSchema::INTEGER,
        )
      MAX_TOPICS = 1000

      def self.call(arguments:, request_context:)
        Tools.ensure_member!(request_context)
        if !defined?(::Assignment)
          raise DiscourseMcp::ToolError, "Plugin discourse-assign nije uključen."
        end
        guardian = request_context.guardian
        group_ids = SiteSetting.robot_mcp_allowed_groups_map

        user_ids =
          if arguments["username"].present?
            target = User.find_by_username(arguments["username"].to_s.delete_prefix("@"))
            if !Tools.it_member?(target)
              raise DiscourseMcp::ToolError,
                    "Korisnik #{arguments["username"]} nije član IT tima. Pregled je samo za dodjele IT tima."
            end
            [target.id]
          else
            User
              .joins(:group_users)
              .where(group_users: { group_id: group_ids })
              .distinct
              .pluck(:id)
          end

        assignments = Assignment.where(active: true)
        team_assignments =
          assignments.where(assigned_to_type: "User", assigned_to_id: user_ids)
        if arguments["username"].blank?
          team_assignments =
            team_assignments.or(assignments.where(assigned_to_type: "Group", assigned_to_id: group_ids))
        end
        assigned_rows = team_assignments.pluck(:topic_id, :assigned_to_type, :assigned_to_id)

        open_topics =
          Topic
            .listable_topics
            .secured(guardian)
            .where(closed: false, archived: false, deleted_at: nil)
        if defined?(::DiscourseSolved)
          open_topics =
            open_topics.where(
              "topics.id NOT IN (SELECT topic_id FROM discourse_solved_solved_topics)",
            )
        end

        scope = open_topics.where(id: assigned_rows.map(&:first).uniq)
        category_ids = team_category_ids
        if arguments["username"].blank? && arguments["include_unassigned"] != false &&
             category_ids.present?
          scope =
            scope.or(
              open_topics.where(category_id: category_ids).where.not(
                id: assignments.where.not(topic_id: nil).select(:topic_id),
              ),
            )
        end

        topics =
          scope
            .includes(:category)
            .order(bumped_at: :desc)
            .limit(MAX_TOPICS)
            .to_a
            .select { |topic| guardian.can_see?(topic) }
        total = topics.size
        assigned_to = assignee_names(assigned_rows)

        words = Tools.keyword_words(arguments["keywords"])
        score = Tools.keyword_scores(topics, words)
        topics = topics.select { |topic| score[topic.id].to_i > 0 } if words.present?

        if (days = arguments["inactive_days"].to_i) > 0
          cutoff = days.days.ago
          topics = topics.select { |topic| (topic.bumped_at || topic.created_at) < cutoff }
        end

        posters = Tools.last_posters(topics)
        waiting = ->(topic) do
          poster = posters[topic.last_post_user_id]
          poster.present? && !Tools.it_member?(poster)
        end
        if [true, false].include?(arguments["waiting_on_it"])
          topics = topics.select { |topic| waiting.call(topic) == arguments["waiting_on_it"] }
        end

        topics =
          if arguments["sort"] == "oldest"
            topics.sort_by { |topic| (topic.bumped_at || topic.created_at).to_f }
          else
            topics.sort_by do |topic|
              [-score[topic.id].to_i, -(topic.bumped_at || topic.created_at).to_f]
            end
          end
        shown = topics.first(arguments.fetch("max_results", 20).to_i)

        Tools.result(
          tasks:
            shown.map do |topic|
              {
                topic_id: topic.id,
                title: topic.title,
                category: topic.category&.name,
                assigned_to: assigned_to[topic.id] || [],
                last_activity: topic.bumped_at&.to_date&.iso8601,
                posts_count: topic.posts_count,
                last_poster: posters[topic.last_post_user_id]&.username,
                waiting_on_it: waiting.call(topic),
                url: "#{Discourse.base_url}#{topic.relative_url}",
              }
            end,
          total_open: total,
          matching: topics.size,
        )
      end

      def self.team_category_ids
        SiteSetting.robot_mcp_team_task_categories.to_s.split("|").map(&:to_i) - [0]
      end

      def self.assignee_names(rows)
        users =
          User.where(id: rows.select { |r| r[1] == "User" }.map(&:last)).pluck(:id, :username).to_h
        groups =
          Group.where(id: rows.select { |r| r[1] == "Group" }.map(&:last)).pluck(:id, :name).to_h
        rows.each_with_object({}) do |(topic_id, type, id), names|
          name = type == "Group" ? groups[id] : users[id]
          (names[topic_id] ||= []) << name if name && !names[topic_id]&.include?(name)
        end
      end
    end

    module CheckSecrets
      REQUIRED_SCOPES = [DiscourseMcp::Scopes::CONTENT_READ].freeze
      OUTPUT_SCHEMA =
        DiscourseMcp::OutputSchema.object(
          clean: DiscourseMcp::OutputSchema::BOOLEAN,
          findings: DiscourseMcp::OutputSchema::OBJECT_ARRAY,
        )

      def self.call(arguments:, request_context:)
        Tools.ensure_member!(request_context)
        findings = SecretScanner.scan(arguments.fetch("text"))
        Tools.result(clean: findings.empty?, findings: findings)
      end
    end

    module CreateWikiTopic
      REQUIRED_SCOPES = [DiscourseMcp::Scopes::CONTENT_WRITE].freeze
      OUTPUT_SCHEMA =
        DiscourseMcp::OutputSchema.object(
          topic_id: DiscourseMcp::OutputSchema::INTEGER,
          title: DiscourseMcp::OutputSchema::STRING,
          url: DiscourseMcp::OutputSchema::STRING,
          username: DiscourseMcp::OutputSchema::STRING,
        )

      def self.call(arguments:, request_context:)
        user = Tools.ensure_member!(request_context)
        if Tools.wiki_category_id.zero?
          raise DiscourseMcp::ToolError, "Kategorija za IT-Wiki nije podešena."
        end
        SecretScanner.ensure_clean!(arguments.fetch("title"), arguments.fetch("raw"))
        post =
          Tools.create_post!(
            user,
            title: arguments.fetch("title"),
            raw: arguments.fetch("raw"),
            category: Tools.wiki_category_id,
            tags: Array(arguments["tags"]),
          )
        Tools.result(
          topic_id: post.topic_id,
          title: post.topic.title,
          url: post.topic.url,
          username: post.user.username,
        )
      end
    end

    module WikiReply
      REQUIRED_SCOPES = [DiscourseMcp::Scopes::CONTENT_WRITE].freeze
      OUTPUT_SCHEMA =
        DiscourseMcp::OutputSchema.object(
          topic_id: DiscourseMcp::OutputSchema::INTEGER,
          post_number: DiscourseMcp::OutputSchema::INTEGER,
          url: DiscourseMcp::OutputSchema::STRING,
          username: DiscourseMcp::OutputSchema::STRING,
        )

      def self.call(arguments:, request_context:)
        user = Tools.ensure_member!(request_context)
        topic =
          Tools.find_topic!(arguments.fetch("topic_id"), request_context, [Tools.wiki_category_id])
        SecretScanner.ensure_clean!(arguments.fetch("raw"))
        post = Tools.create_post!(user, topic_id: topic.id, raw: arguments.fetch("raw"))
        Tools.result(
          topic_id: post.topic_id,
          post_number: post.post_number,
          url: post.full_url,
          username: post.user.username,
        )
      end
    end

    module CreateTopic
      def self.call(arguments:, request_context:)
        user = Tools.ensure_member!(request_context)
        category_id = (arguments["category_id"] || Tools.wiki_category_id).to_i
        category = ::Category.find_by(id: category_id)
        if category.blank? || !request_context.guardian.can_create_topic_on_category?(category)
          raise DiscourseMcp::ToolError,
                "Kategorija nije pronađena ili prijavljeni korisnik u njoj ne smije otvarati teme."
        end
        SecretScanner.ensure_clean!(arguments.fetch("title"), arguments.fetch("raw"))
        post =
          Tools.create_post!(
            user,
            title: arguments.fetch("title"),
            raw: arguments.fetch("raw"),
            category: category.id,
            tags: Array(arguments["tags"]),
          )
        Tools.result(
          topic_id: post.topic_id,
          title: post.topic.title,
          url: post.topic.url,
          username: post.user.username,
        )
      end
    end

    module Reply
      def self.call(arguments:, request_context:)
        user = Tools.ensure_member!(request_context)
        topic = Tools.find_topic!(arguments.fetch("topic_id"), request_context, nil)
        if !request_context.guardian.can_create_post_on_topic?(topic)
          raise DiscourseMcp::ToolError,
                "Prijavljeni korisnik ne smije odgovarati u ovu temu (zatvorena, arhivirana ili bez prava)."
        end
        SecretScanner.ensure_clean!(arguments.fetch("raw"))
        attrs = { topic_id: topic.id, raw: arguments.fetch("raw") }
        attrs[:reply_to_post_number] = arguments["reply_to_post_number"].to_i if arguments[
          "reply_to_post_number"
        ]
        post = Tools.create_post!(user, **attrs)
        Tools.result(
          topic_id: post.topic_id,
          post_number: post.post_number,
          url: post.full_url,
          username: post.user.username,
        )
      end
    end

    module MyTasks
      REQUIRED_SCOPES = [DiscourseMcp::Scopes::CONTENT_READ].freeze
      OUTPUT_SCHEMA =
        DiscourseMcp::OutputSchema.object(
          tasks: DiscourseMcp::OutputSchema::OBJECT_ARRAY,
          total_open: DiscourseMcp::OutputSchema::INTEGER,
          matching: DiscourseMcp::OutputSchema::INTEGER,
        )

      def self.call(arguments:, request_context:)
        user = Tools.ensure_member!(request_context)
        topics = Tools.my_open_tasks(user)
        ids = topics.map(&:id)

        reported =
          PostCustomField
            .joins(:post)
            .where(name: REPORTED_FIELD, posts: { topic_id: ids, user_id: user.id })
            .where("posts.created_at > ?", RECENT_REPORT_DAYS.days.ago)
            .group("posts.topic_id")
            .maximum("posts.created_at")
        my_last_post =
          Post.where(topic_id: ids, user_id: user.id).group(:topic_id).maximum(:created_at)

        words = arguments["keywords"].to_s.downcase.scan(/[\p{L}\p{N}_.-]{3,}/).uniq
        score = {}
        if words.present?
          first_posts = Post.where(topic_id: ids, post_number: 1).pluck(:topic_id, :raw).to_h
          topics.each do |topic|
            haystack = "#{topic.title} #{first_posts[topic.id]}".downcase
            score[topic.id] = words.count { |word| haystack.include?(word) }
          end
          topics = topics.select { |topic| score[topic.id].to_i > 0 || reported[topic.id] }
        end

        if (days = arguments["inactive_days"].to_i) > 0
          cutoff = days.days.ago
          topics = topics.select { |topic| (topic.bumped_at || topic.created_at) < cutoff }
        end

        limit = arguments.fetch("max_results", 10).to_i
        topics =
          if arguments["sort"] == "oldest"
            topics.sort_by { |topic| (topic.bumped_at || topic.created_at).to_f }
          else
            topics.sort_by do |topic|
              [
                reported[topic.id] ? 0 : 1,
                -score[topic.id].to_i,
                -(reported[topic.id] || topic.bumped_at || topic.created_at).to_f,
              ]
            end
          end
        shown = topics.first(limit)
        last_posters = User.where(id: shown.map(&:last_post_user_id).compact.uniq).index_by(&:id)
        Tools.result(
          tasks:
            shown.map do |topic|
              last_poster = last_posters[topic.last_post_user_id]
              {
                topic_id: topic.id,
                title: topic.title,
                category: topic.category&.name,
                last_activity: topic.bumped_at&.to_date&.iso8601,
                posts_count: topic.posts_count,
                my_last_post: my_last_post[topic.id]&.to_date&.iso8601,
                last_poster: last_poster&.username,
                waiting_on_it: last_poster.present? && !Tools.it_member?(last_poster),
                recently_reported: reported.key?(topic.id),
                url: "#{Discourse.base_url}#{topic.relative_url}",
              }
            end,
          total_open: ids.size,
          matching: topics.size,
        )
      end
    end

    module TaskContext
      REQUIRED_SCOPES = [DiscourseMcp::Scopes::CONTENT_READ].freeze
      OUTPUT_SCHEMA =
        DiscourseMcp::OutputSchema.object(
          topic: DiscourseMcp::OutputSchema::OBJECT,
          first_post: DiscourseMcp::OutputSchema::OBJECT,
          last_posts: DiscourseMcp::OutputSchema::OBJECT_ARRAY,
        )

      def self.call(arguments:, request_context:)
        Tools.ensure_member!(request_context)
        topic = Tools.find_assigned_topic!(arguments.fetch("topic_id"), request_context)
        posts = topic.posts.secured(request_context.guardian).where(deleted_at: nil).includes(:uploads)
        first = posts.find_by(post_number: 1)
        last_count = arguments.fetch("last_posts", 5).to_i
        last =
          posts.where.not(post_number: 1).order(post_number: :desc).limit(last_count).to_a.reverse
        row = ->(post, limit) do
          {
            post_id: post.id,
            post_number: post.post_number,
            username: post.username,
            created_at: post.created_at.iso8601,
            raw: Tools.truncate(post.raw, limit),
            **Tools.post_files(post),
          }
        end
        Tools.result(
          topic: {
            id: topic.id,
            title: topic.title,
            category: topic.category&.name,
            url: "#{Discourse.base_url}#{topic.relative_url}",
            posts_count: topic.posts_count,
            closed: topic.closed,
            solved: Tools.solved?(topic),
          },
          first_post: first ? row.call(first, 8_000) : {},
          last_posts: last.map { |post| row.call(post, 4_000) },
        )
      end
    end

    module TaskReply
      REQUIRED_SCOPES = [DiscourseMcp::Scopes::CONTENT_WRITE].freeze
      OUTPUT_SCHEMA =
        DiscourseMcp::OutputSchema.object(
          topic_id: DiscourseMcp::OutputSchema::INTEGER,
          post_number: DiscourseMcp::OutputSchema::INTEGER,
          url: DiscourseMcp::OutputSchema::STRING,
          username: DiscourseMcp::OutputSchema::STRING,
          erp_time_url: DiscourseMcp::OutputSchema::STRING_OR_NULL,
        )

      def self.call(arguments:, request_context:)
        user = Tools.ensure_member!(request_context)
        topic = Tools.find_assigned_topic!(arguments.fetch("topic_id"), request_context)
        if (topic.closed || Tools.solved?(topic)) && !arguments["confirm_closed"]
          state = topic.closed ? "zatvorena" : "označena kao riješena"
          raise DiscourseMcp::ToolError,
                "Tema ##{topic.id} je #{state}. Pitaj korisnika da li ipak želi javiti; ako da, pozovi ponovo sa confirm_closed=true."
        end
        SecretScanner.ensure_clean!(arguments.fetch("raw"))
        post = Tools.create_post!(user, topic_id: topic.id, raw: arguments.fetch("raw"))
        post.custom_fields[REPORTED_FIELD] = arguments.fetch("kind")
        post.save_custom_fields
        Tools.result(
          topic_id: post.topic_id,
          post_number: post.post_number,
          url: post.full_url,
          username: post.user.username,
          erp_time_url: Tools.erp_time_url(post, user),
        )
      end
    end

    module TaskSolve
      REQUIRED_SCOPES = [DiscourseMcp::Scopes::CONTENT_WRITE].freeze
      OUTPUT_SCHEMA =
        DiscourseMcp::OutputSchema.object(
          topic_id: DiscourseMcp::OutputSchema::INTEGER,
          post_number: DiscourseMcp::OutputSchema::INTEGER,
          url: DiscourseMcp::OutputSchema::STRING,
          erp_time_url: DiscourseMcp::OutputSchema::STRING_OR_NULL,
        )

      def self.call(arguments:, request_context:)
        user = Tools.ensure_member!(request_context)
        topic = Tools.find_assigned_topic!(arguments.fetch("topic_id"), request_context)
        if !defined?(::DiscourseSolved)
          raise DiscourseMcp::ToolError, "Plugin discourse-solved nije uključen."
        end
        if Tools.solved?(topic)
          raise DiscourseMcp::ToolError, "Tema ##{topic.id} je već označena kao riješena."
        end

        posts = topic.posts.secured(request_context.guardian).where(deleted_at: nil)
        post =
          if arguments["post_number"].present?
            posts.find_by(post_number: arguments["post_number"].to_i)
          else
            posts.where(user_id: user.id).where.not(post_number: 1).order(post_number: :desc).first
          end
        if post.blank?
          raise DiscourseMcp::ToolError,
                "Nema posta za rješenje. Navedi post_number (tvoj zadnji post u temi nije pronađen)."
        end
        if post.post_number == 1
          raise DiscourseMcp::ToolError,
                "Prvi post (zadatak) ne može biti rješenje; navedi odgovor."
        end
        if !request_context.guardian.can_accept_answer?(topic, post)
          raise DiscourseMcp::ToolError, "Nemaš pravo označiti rješenje u ovoj temi."
        end

        outcome = ::DiscourseSolved.accept_answer!(post, user, topic: topic)
        if outcome.respond_to?(:failure?) && outcome.failure?
          raise DiscourseMcp::ToolError, "Označavanje rješenja nije uspjelo."
        end
        Tools.result(
          topic_id: topic.id,
          post_number: post.post_number,
          url: post.full_url,
          erp_time_url: Tools.erp_time_url(post, user),
        )
      end
    end

    module TaskClose
      REQUIRED_SCOPES = [DiscourseMcp::Scopes::CONTENT_WRITE].freeze
      OUTPUT_SCHEMA =
        DiscourseMcp::OutputSchema.object(
          topic_id: DiscourseMcp::OutputSchema::INTEGER,
          closed: DiscourseMcp::OutputSchema::BOOLEAN,
          note_url: DiscourseMcp::OutputSchema::STRING_OR_NULL,
          url: DiscourseMcp::OutputSchema::STRING,
        )

      def self.call(arguments:, request_context:)
        user = Tools.ensure_member!(request_context)
        topic = Tools.find_assigned_topic!(arguments.fetch("topic_id"), request_context)
        Tools.ensure_confirmed!(arguments, "Zatvaranje teme")
        raise DiscourseMcp::ToolError, "Tema ##{topic.id} je već zatvorena." if topic.closed
        if !request_context.guardian.can_close_topic?(topic)
          raise DiscourseMcp::ToolError, "Nemaš pravo zatvoriti temu ##{topic.id}."
        end
        SecretScanner.ensure_clean!(arguments["raw"]) if arguments["raw"].present?

        note = Tools.create_note!(user, topic, arguments["raw"], "close")
        topic.update_status("closed", true, user)
        Tools.result(
          topic_id: topic.id,
          closed: topic.reload.closed,
          note_url: note&.full_url,
          url: "#{Discourse.base_url}#{topic.relative_url}",
        )
      end
    end

    module TaskReassign
      REQUIRED_SCOPES = [DiscourseMcp::Scopes::CONTENT_WRITE].freeze
      OUTPUT_SCHEMA =
        DiscourseMcp::OutputSchema.object(
          topic_id: DiscourseMcp::OutputSchema::INTEGER,
          assigned_to: DiscourseMcp::OutputSchema::STRING,
          note_url: DiscourseMcp::OutputSchema::STRING_OR_NULL,
          url: DiscourseMcp::OutputSchema::STRING,
        )

      def self.call(arguments:, request_context:)
        user = Tools.ensure_member!(request_context)
        topic = Tools.find_assigned_topic!(arguments.fetch("topic_id"), request_context)
        Tools.ensure_confirmed!(arguments, "Prebacivanje teme")

        target = User.find_by_username(arguments.fetch("username").to_s.delete_prefix("@"))
        if !Tools.it_member?(target)
          colleagues =
            User
              .joins(:group_users)
              .where(group_users: { group_id: SiteSetting.robot_mcp_allowed_groups_map })
              .where.not(id: user.id)
              .distinct
              .pluck(:username)
          raise DiscourseMcp::ToolError,
                "Temu možeš prebaciti samo kolegi iz IT tima: #{colleagues.sort.join(", ")}."
        end
        raise DiscourseMcp::ToolError, "Tema je već dodijeljena tebi." if target.id == user.id
        SecretScanner.ensure_clean!(arguments["raw"]) if arguments["raw"].present?

        assignment = ::Assigner.new(topic, user).assign(target)
        if !assignment[:success]
          raise DiscourseMcp::ToolError,
                "Prebacivanje nije uspjelo (#{assignment[:reason] || "nepoznat razlog"})."
        end
        note = Tools.create_note!(user, topic, arguments["raw"], "reassign")
        Tools.result(
          topic_id: topic.id,
          assigned_to: target.username,
          note_url: note&.full_url,
          url: "#{Discourse.base_url}#{topic.relative_url}",
        )
      end
    end

    module CleanupPrompt
      REQUIRED_SCOPES = [DiscourseMcp::Scopes::CONTENT_READ].freeze

      def self.call(arguments:, request_context:)
        Tools.ensure_member!(request_context)
        text = CLEANUP_INSTRUCTIONS
        text += "\nNapomena korisnika: #{arguments["opis"]}\n" if arguments["opis"].present?
        {
          description: "Očisti stare obaveze",
          messages: [{ role: "user", content: { type: "text", text: text } }],
        }
      end
    end

    module ReportPrompt
      REQUIRED_SCOPES = [DiscourseMcp::Scopes::CONTENT_READ].freeze

      def self.call(arguments:, request_context:)
        Tools.ensure_member!(request_context)
        text = REPORT_INSTRUCTIONS
        text += "\nŠta treba javiti: #{arguments["opis"]}\n" if arguments["opis"].present?
        {
          description: "Javi ovo na forum",
          messages: [{ role: "user", content: { type: "text", text: text } }],
        }
      end
    end

    module DocumentPrompt
      REQUIRED_SCOPES = [DiscourseMcp::Scopes::CONTENT_READ].freeze

      def self.call(arguments:, request_context:)
        Tools.ensure_member!(request_context)
        text = DOCUMENT_INSTRUCTIONS
        text += "\nŠta treba dokumentovati: #{arguments["opis"]}\n" if arguments["opis"].present?
        {
          description: "Dokumentuj u IT-Wiki",
          messages: [{ role: "user", content: { type: "text", text: text } }],
        }
      end
    end
  end
end
