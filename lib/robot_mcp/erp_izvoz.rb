# frozen_string_literal: true

# Izvoz iz ERP MCP servisa (erp_izvoz) do korisnika na forumu.
#
# Tok:
# 1. Bot pozove MCP alat erp_izvoz. Plugin presretne rezultat (ErpUserHeader::ToolPatch) i zapamti
#    izvozId, sha256, ime fajla i rok, vezano za razgovor (PM) i korisnika koji pita.
# 2. Bot pozove robot_prilozi_izvoz(izvozId). Plugin prihvata samo zapamćen izvozId iz istog razgovora,
#    preuzme fajl sa servisa (GET /izvoz/<id>, isti ključ kao MCP + X-Robot-User), provjeri SHA-256
#    (alat = zaglavlje = fajl) i sačuva ga izvan javnog foldera.
# 3. Korisnik dobija link /robot-mcp/izvoz/<token>. Ruta traži prijavu i vraća fajl samo onome ko smije
#    vidjeti taj razgovor; inače 404. Svako preuzimanje se loguje.
# 4. Posao svakih sat vremena briše fajlove i zapise kojima je prošao rok (vrijediDo sa servisa).
module ::RobotMcp
  module ErpIzvoz
    TOOL_NAME = "erp_izvoz"
    ID_FORMAT = /\Aizv_[A-Za-z0-9_-]{22}\z/
    TOKEN_FORMAT = /\A[A-Za-z0-9_-]{22}\z/
    SHA_FORMAT = /\A[a-f0-9]{64}\z/
    MAX_BYTES = 26.megabytes
    MAX_TTL = 8.days
    DIR = "/shared/robot-mcp-izvoz"
    XLSX_TYPE = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
    IZVOZ_PREFIX = "izvoz:"
    FAJL_PREFIX = "izvoz_fajl:"

    module_function

    def get(key)
      data = PluginStore.get(::RobotMcp::PLUGIN_NAME, key)
      data.is_a?(Hash) ? data.with_indifferent_access : nil
    end

    def set(key, data)
      PluginStore.set(::RobotMcp::PLUGIN_NAME, key, data)
    end

    def remove(key)
      PluginStore.remove(::RobotMcp::PLUGIN_NAME, key)
    end

    def expiry(value)
      t = Time.zone.parse(value.to_s) rescue nil
      t = MAX_TTL.from_now if t.nil? || t > MAX_TTL.from_now
      t
    end

    # Poziva se iz ErpUserHeader::ToolPatch poslije svakog MCP poziva prema ERP serveru.
    def remember!(tool, context, result)
      return unless tool.class.respond_to?(:tool_name) && tool.class.tool_name.to_s == TOOL_NAME
      return unless context&.user && context.private_message && context.topic_id.present?
      text = result.is_a?(Hash) ? result[:result] : nil
      return unless text.is_a?(String)
      data = JSON.parse(text) rescue nil
      return unless data.is_a?(Hash)
      id = data["izvozId"].to_s
      sha = data["sha256"].to_s.downcase
      return unless id.match?(ID_FORMAT) && sha.match?(SHA_FORMAT)

      set(
        "#{IZVOZ_PREFIX}#{id}",
        {
          user_id: context.user.id,
          username: context.user.username,
          pm_topic_id: context.topic_id,
          server_id: tool.class.server_id,
          sha256: sha,
          fajl: data["fajl"].to_s,
          broj_redova: data["brojRedova"],
          odsjeceno: data["odsjeceno"],
          vrijedi_do: expiry(data["vrijediDo"]).iso8601,
          created_at: Time.zone.now.iso8601,
        },
      )
    rescue StandardError => e
      Rails.logger.warn("[robot-mcp] erp_izvoz remember: #{e.class}: #{e.message}")
    end

    def safe_filename(name, fallback)
      name = name.to_s.strip
      name = fallback.to_s if name.blank?
      base = File.basename(name, ".*").gsub(/[^\p{L}\p{N}._ -]/, "_").squeeze("_").strip[0, 120]
      base = "izvoz" if base.blank?
      "#{base}.xlsx"
    end

    def filename_from_disposition(value)
      value = value.to_s
      if (m = value.match(/filename\*\s*=\s*UTF-8''([^;]+)/i))
        return CGI.unescape(m[1].strip).force_encoding("UTF-8").scrub("_")
      end
      if (m = value.match(/filename\s*=\s*"?([^";]+)"?/i))
        return m[1].strip
      end
      nil
    end

    def ensure_dir!
      FileUtils.mkdir_p(DIR) unless Dir.exist?(DIR)
      raise "folder za izvoz nije upisiv" unless File.writable?(DIR)
    end

    # Preuzmi fajl sa servisa. Vraća [path, filename] ili baca grešku s porukom za bota.
    def download!(record, izvoz_id, username)
      server = AiMcpServer.find_by(id: record[:server_id])
      raise "MCP server nije pronađen" unless server
      base = URI.parse(server.url)
      uri = URI.parse("#{base.scheme}://#{base.host}#{base.port && ![80, 443].include?(base.port) ? ":#{base.port}" : ""}/izvoz/#{izvoz_id}")

      ensure_dir!
      tmp = File.join(DIR, ".tmp-#{SecureRandom.hex(8)}")
      digest = Digest::SHA256.new
      total = 0
      status = nil
      header_sha = nil
      disposition = nil

      FinalDestination::HTTP.start(
        uri.hostname,
        uri.port,
        use_ssl: uri.scheme == "https",
        open_timeout: 15,
        read_timeout: 120,
      ) do |http|
        request = FinalDestination::HTTP::Get.new(uri.request_uri)
        request["User-Agent"] = "Discourse-Robot-MCP"
        if server.auth_header.present? && (value = server.auth_header_value).present?
          request[server.auth_header] = value
        end
        request[::RobotMcp::ErpUserHeader::HEADER] = username
        http.request(request) do |response|
          status = response.code.to_i
          header_sha = response["X-Izvoz-Sha256"].to_s.downcase
          disposition = response["Content-Disposition"]
          next unless status == 200
          File.open(tmp, "wb", 0o600) do |f|
            response.read_body do |chunk|
              total += chunk.bytesize
              raise "fajl je veći od dozvoljenog" if total > MAX_BYTES
              digest << chunk
              f.write(chunk)
            end
          end
        end
      end

      raise "izvoz nije dostupan ili je istekao" if status == 404
      raise "servis je odbio prijavu (#{status})" if status == 401 || status == 403
      raise "servis je vratio grešku #{status}" unless status == 200

      actual = digest.hexdigest
      unless actual == record[:sha256] && header_sha == record[:sha256]
        raise "provjera fajla nije prošla (SHA-256 se ne poklapa)"
      end

      [tmp, safe_filename(filename_from_disposition(disposition), record[:fajl])]
    rescue StandardError
      File.delete(tmp) if tmp && File.exist?(tmp)
      raise
    end

    def cleanup!
      now = Time.zone.now
      PluginStoreRow
        .where(plugin_name: ::RobotMcp::PLUGIN_NAME)
        .where("key LIKE ? OR key LIKE ?", "#{IZVOZ_PREFIX}%", "#{FAJL_PREFIX}%")
        .find_each do |row|
          data = (JSON.parse(row.value) rescue nil)
          until_time = data.is_a?(Hash) ? (Time.zone.parse(data["vrijedi_do"].to_s) rescue nil) : nil
          next if until_time && until_time > now
          if row.key.start_with?(FAJL_PREFIX) && data.is_a?(Hash) && data["path"].to_s.start_with?("#{DIR}/")
            File.delete(data["path"]) if File.exist?(data["path"])
          end
          row.destroy
        end
      # Siročad (npr. prekinuto preuzimanje).
      if Dir.exist?(DIR)
        Dir.glob(File.join(DIR, "{*,.tmp-*}")).each do |path|
          File.delete(path) if File.file?(path) && File.mtime(path) < MAX_TTL.ago
        end
      end
    end

    class RobotPriloziIzvoz < ::DiscourseAi::Agents::Tools::Tool
      def self.name
        "robot_prilozi_izvoz"
      end

      def self.signature
        {
          name: name,
          description:
            "Priloži korisniku Excel fajl koji je napravio MCP alat erp_izvoz u OVOM razgovoru. Daj izvozId " \
              "koji je erp_izvoz vratio. Alat vraća link; stavi ga u odgovor tačno kako je vraćen. Ne prepisuj " \
              "redove izvoza u odgovor. Ako je izvoz odsječen (odsjeceno = true), reci to korisniku.",
          parameters: [
            { name: "izvozId", description: "izvozId iz rezultata erp_izvoz", type: "string", required: true },
          ],
        }
      end

      def self.available_for_context?(context)
        SiteSetting.robot_mcp_enabled && context&.user.present? && context.private_message &&
          context.topic_id.present?
      end

      def invoke
        user = context.user
        unless user && context.private_message && context.topic_id.present?
          return error_response("Ovaj alat radi samo u privatnoj poruci s botom.")
        end

        id = parameters[:izvozId].to_s.strip
        return error_response("Neispravan izvozId.") unless id.match?(::RobotMcp::ErpIzvoz::ID_FORMAT)

        record = ::RobotMcp::ErpIzvoz.get("#{::RobotMcp::ErpIzvoz::IZVOZ_PREFIX}#{id}")
        unless record && record[:user_id] == user.id && record[:pm_topic_id] == context.topic_id
          return error_response("Ovaj izvoz nije napravljen u ovom razgovoru. Napravi novi izvoz alatom erp_izvoz.")
        end
        if Time.zone.parse(record[:vrijedi_do].to_s) < Time.zone.now
          return error_response("Izvoz je istekao. Napravi novi izvoz alatom erp_izvoz.")
        end

        if record[:token].present?
          existing = ::RobotMcp::ErpIzvoz.get("#{::RobotMcp::ErpIzvoz::FAJL_PREFIX}#{record[:token]}")
          return success(record, existing) if existing && File.exist?(existing[:path].to_s)
        end

        tmp, filename = ::RobotMcp::ErpIzvoz.download!(record, id, user.username)
        token = SecureRandom.urlsafe_base64(16)[0, 22]
        path = File.join(::RobotMcp::ErpIzvoz::DIR, "#{token}.xlsx")
        File.rename(tmp, path)
        file = {
          path: path,
          filename: filename,
          izvoz_id: id,
          user_id: user.id,
          pm_topic_id: context.topic_id,
          sha256: record[:sha256],
          size: File.size(path),
          vrijedi_do: record[:vrijedi_do],
          created_at: Time.zone.now.iso8601,
          preuzimanja: [],
        }
        ::RobotMcp::ErpIzvoz.set("#{::RobotMcp::ErpIzvoz::FAJL_PREFIX}#{token}", file)
        ::RobotMcp::ErpIzvoz.set("#{::RobotMcp::ErpIzvoz::IZVOZ_PREFIX}#{id}", record.merge(token: token))
        Rails.logger.info(
          "[robot-mcp] izvoz priložen user=#{user.username} izvoz=#{id} pm=#{context.topic_id} bytes=#{file[:size]}",
        )
        success(record.merge(token: token), file.with_indifferent_access)
      rescue StandardError => e
        Rails.logger.warn("[robot-mcp] robot_prilozi_izvoz: #{e.class}: #{e.message}")
        error_response("Fajl nije priložen: #{e.message}.")
      end

      def description_args
        { izvozId: parameters[:izvozId].to_s }
      end

      private

      def success(record, file)
        link = "#{Discourse.base_path}/robot-mcp/izvoz/#{record[:token]}"
        {
          status: "prilozeno",
          # "|attachment" daje klasu attachment: forum tada link otvara direktno sa servera,
          # a ne kroz rutiranje u pregledniku (koje ne zna ovu rutu i pokaže 404).
          link: "[#{file[:filename]}|attachment](#{link})",
          fajl: file[:filename],
          broj_redova: record[:broj_redova],
          odsjeceno: record[:odsjeceno],
          vrijedi_do: record[:vrijedi_do],
          napomena: "Link radi samo učesnicima ovog razgovora i ističe #{record[:vrijedi_do]}.",
        }
      end
    end

    class IzvozController < ::ApplicationController
      requires_plugin ::RobotMcp::PLUGIN_NAME
      requires_login
      skip_before_action :check_xhr, :preload_json, raise: false

      def show
        token = params[:token].to_s
        raise Discourse::NotFound unless SiteSetting.robot_mcp_enabled && token.match?(TOKEN_FORMAT)
        file = ::RobotMcp::ErpIzvoz.get("#{FAJL_PREFIX}#{token}")
        raise Discourse::NotFound unless file
        topic = Topic.find_by(id: file[:pm_topic_id])
        raise Discourse::NotFound unless topic && guardian.can_see?(topic)
        until_time = Time.zone.parse(file[:vrijedi_do].to_s) rescue nil
        raise Discourse::NotFound unless until_time && until_time > Time.zone.now
        path = file[:path].to_s
        raise Discourse::NotFound unless path.start_with?("#{DIR}/") && File.exist?(path)

        log = Array(file[:preuzimanja]).last(49) + [{ user: current_user.username, at: Time.zone.now.iso8601 }]
        ::RobotMcp::ErpIzvoz.set("#{FAJL_PREFIX}#{token}", file.merge(preuzimanja: log))
        Rails.logger.info("[robot-mcp] izvoz preuzet user=#{current_user.username} izvoz=#{file[:izvoz_id]}")

        response.headers["Cache-Control"] = "no-store"
        response.headers["X-Content-Type-Options"] = "nosniff"
        send_file path, filename: file[:filename], type: XLSX_TYPE, disposition: "attachment"
      end
    end
  end
end

module ::Jobs
  class RobotMcpIzvozCleanup < ::Jobs::Scheduled
    every 1.hour

    def execute(_args)
      ::RobotMcp::ErpIzvoz.cleanup! if SiteSetting.robot_mcp_enabled
    end
  end
end
