# frozen_string_literal: true

describe RobotMcp::Tools do
  def request_context(user, private_messages: false)
    instance_double(
      DiscourseMcp::RequestContext,
      :user => user,
      :user_id => user.id,
      :guardian => user.guardian,
      :has_scopes? => private_messages,
      :result_fits? => true,
    )
  end

  fab!(:it_group, :group)
  fab!(:member) { Fabricate(:user, refresh_auto_groups: true) }
  fab!(:outsider) { Fabricate(:user, refresh_auto_groups: true) }
  fab!(:wiki) { Fabricate(:category, name: "IT-Wiki") }
  fab!(:general) { Fabricate(:category, name: "Opšte") }
  fab!(:secret_group, :group)
  fab!(:hidden) { Fabricate(:private_category, group: secret_group, name: "Skriveno") }
  fab!(:general_topic) do
    Fabricate(:topic, category: general, title: "Mikrotik u skladištu Ilidža")
  end
  fab!(:general_post) do
    Fabricate(:post, topic: general_topic, raw: "Mikrotik u skladištu, lozinka je u trezoru")
  end
  fab!(:hidden_topic) { Fabricate(:topic, category: hidden, title: "Skrivena tema o Mikrotiku") }
  fab!(:hidden_post) { Fabricate(:post, topic: hidden_topic, raw: "Mikrotik tajna tema") }

  before do
    SiteSetting.robot_mcp_enabled = true
    SiteSetting.robot_mcp_wiki_category_id = wiki.id
    SiteSetting.robot_mcp_allowed_groups = it_group.id.to_s
    SiteSetting.robot_mcp_read_categories = ""
    it_group.add(member)
  end

  def call(mod, user, args, **context)
    mod.call(arguments: args, request_context: request_context(user, **context))
  end

  def structured(result)
    result[:structuredContent] || result["structuredContent"] || result
  end

  describe "reading" do
    it "reads any topic the user can see when no category limit is set" do
      out = structured(call(RobotMcp::Tools::ReadTopic, member, { "topic_id" => general_topic.id }))
      expect(out[:posts].first[:raw]).to include("Mikrotik")
    end

    it "never reads topics the user cannot see" do
      expect {
        call(RobotMcp::Tools::ReadTopic, member, { "topic_id" => hidden_topic.id })
      }.to raise_error(DiscourseMcp::ToolError)
    end

    it "never reads private messages" do
      pm = Fabricate(:private_message_topic, user: member)
      Fabricate(:post, topic: pm, user: member)
      expect { call(RobotMcp::Tools::ReadTopic, member, { "topic_id" => pm.id }) }.to raise_error(
        DiscourseMcp::ToolError,
      )
    end

    it "still honours a configured category limit" do
      SiteSetting.robot_mcp_read_categories = wiki.id.to_s
      expect {
        call(RobotMcp::Tools::ReadTopic, member, { "topic_id" => general_topic.id })
      }.to raise_error(DiscourseMcp::ToolError)
    end

    it "searches everything visible" do
      SearchIndexer.enable
      SearchIndexer.index(general_post, force: true)
      SearchIndexer.index(hidden_post, force: true)
      out = structured(call(RobotMcp::Tools::Search, member, { "query" => "Mikrotik" }))
      ids = out[:results].map { |r| r[:topic_id] }
      expect(ids).to include(general_topic.id)
      expect(ids).not_to include(hidden_topic.id)
    end

    it "is only for the allowed groups" do
      expect {
        call(RobotMcp::Tools::ReadTopic, outsider, { "topic_id" => general_topic.id })
      }.to raise_error(DiscourseMcp::ToolError)
    end
  end

  describe "writing" do
    it "replies in any topic the user may post in" do
      out =
        structured(
          call(
            RobotMcp::Tools::Reply,
            member,
            {
              "topic_id" => general_topic.id,
              "raw" => "Dopuna: lozinka: [vault ask=\"Mikrotik admin\"]",
            },
          ),
        )
      expect(out[:post_number]).to eq(2)
      expect(general_topic.reload.posts.last.user).to eq(member)
    end

    it "refuses closed topics" do
      general_topic.update!(closed: true)
      expect {
        call(
          RobotMcp::Tools::Reply,
          member,
          { "topic_id" => general_topic.id, "raw" => "odgovor ovdje" },
        )
      }.to raise_error(DiscourseMcp::ToolError)
    end

    it "refuses passwords" do
      expect {
        call(
          RobotMcp::Tools::Reply,
          member,
          { "topic_id" => general_topic.id, "raw" => "lozinka: Hunter2!xyz" },
        )
      }.to raise_error(DiscourseMcp::ToolError, /trezor/)
    end

    it "creates topics in a chosen category, IT-Wiki by default" do
      out =
        structured(
          call(
            RobotMcp::Tools::CreateTopic,
            member,
            {
              "title" => "Novi server za backup u Mostaru",
              "raw" => "Server je podešen, lozinka: [vault ask=\"Backup server root\"]",
              "category_id" => general.id,
            },
          ),
        )
      expect(Topic.find(out[:topic_id]).category).to eq(general)

      out =
        structured(
          call(
            RobotMcp::Tools::CreateTopic,
            member,
            {
              "title" => "Dokumentacija za novi switch",
              "raw" => "Switch je podešen i radi uredno.",
            },
          ),
        )
      expect(Topic.find(out[:topic_id]).category).to eq(wiki)
    end

    it "refuses categories the user cannot post in" do
      expect {
        call(
          RobotMcp::Tools::CreateTopic,
          member,
          {
            "title" => "Pokušaj u skrivenoj kategoriji",
            "raw" => "Ovo ne bi smjelo proći.",
            "category_id" => hidden.id,
          },
        )
      }.to raise_error(DiscourseMcp::ToolError)
    end
  end

  describe "images" do
    fab!(:image) { Fabricate(:image_upload, width: 100, height: 50, original_filename: "greska.png") }

    # The image fabricators change sha1 in memory after create; reload so short_url matches the DB.
    def attach(upload, post)
      upload.reload
      Fabricate(:upload_reference, upload: upload, target: post)
      upload
    end

    def read_image(user, args, **context)
      call(RobotMcp::Tools::ReadImage, user, args, **context)
    end

    it "returns an image from a post the user can see" do
      attach(image, general_post)
      out = read_image(member, { "upload" => image.short_url })
      text, picture = out[:content]
      expect(text[:type]).to eq("text")
      expect(JSON.parse(text[:text])["post_id"]).to eq(general_post.id)
      expect(picture[:type]).to eq("image")
      expect(picture[:mimeType]).to eq("image/png")
      expect(Base64.strict_decode64(picture[:data]).byteslice(0, 8)).to eq("\x89PNG\r\n\x1A\n".b)
      expect(out[:structuredContent][:resized]).to eq(false)
    end

    it "finds the upload by its forum URL and checks post_id" do
      attach(image, general_post)
      out = read_image(member, { "upload" => image.url, "post_id" => general_post.id })
      expect(out[:content].last[:type]).to eq("image")

      other = Fabricate(:post, topic: general_topic)
      expect { read_image(member, { "upload" => image.short_url, "post_id" => other.id }) }.to raise_error(
        DiscourseMcp::ToolError,
      )
    end

    it "refuses images from hidden categories" do
      attach(image, hidden_post)
      expect { read_image(member, { "upload" => image.short_url }) }.to raise_error(
        DiscourseMcp::ToolError,
      )
    end

    it "refuses images from deleted posts" do
      attach(image, general_post)
      general_post.trash!
      expect { read_image(member, { "upload" => image.short_url }) }.to raise_error(
        DiscourseMcp::ToolError,
      )
    end

    it "refuses images from private messages without the private-messages scope" do
      pm_post = Fabricate(:private_message_post, user: member)
      attach(image, pm_post)
      expect { read_image(member, { "upload" => image.short_url }) }.to raise_error(
        DiscourseMcp::ToolError,
      )
      out = read_image(member, { "upload" => image.short_url }, private_messages: true)
      expect(out[:content].last[:type]).to eq("image")
    end

    it "is only for the allowed groups" do
      attach(image, general_post)
      expect { read_image(outsider, { "upload" => image.short_url }) }.to raise_error(
        DiscourseMcp::ToolError,
      )
    end

    it "refuses files that are not images" do
      pdf = Fabricate(:upload, extension: "pdf", original_filename: "racun.pdf")
      attach(pdf, general_post)
      expect { read_image(member, { "upload" => pdf.short_url }) }.to raise_error(
        DiscourseMcp::ToolError,
        /nije slika/,
      )
    end

    it "downsizes large images" do
      large = Fabricate(:image_upload, width: 3000, height: 1500)
      attach(large, general_post)
      out = read_image(member, { "upload" => large.short_url })
      meta = out[:structuredContent]
      expect(meta[:resized]).to eq(true)
      expect([meta[:width], meta[:height]].max).to be <= RobotMcp::Tools::ReadImage::MAX_SIDE
      expect(out[:content].last[:type]).to eq("image")
    end

    it "refuses huge originals with a clear error" do
      huge = Fabricate(:upload, filesize: 30.megabytes)
      attach(huge, general_post)
      expect { read_image(member, { "upload" => huge.short_url }) }.to raise_error(
        DiscourseMcp::ToolError,
        /prevelika/,
      )
    end

    it "lists images and attachments when reading a topic" do
      attach(image, general_post)
      pdf = Fabricate(:upload, extension: "pdf", original_filename: "racun.pdf")
      attach(pdf, general_post)
      out = structured(call(RobotMcp::Tools::ReadTopic, member, { "topic_id" => general_topic.id }))
      post = out[:posts].first
      expect(post[:images]).to contain_exactly(
        { upload: image.short_url, filename: "greska.png", width: 100, height: 50 },
      )
      expect(post[:attachments].map { |a| a[:filename] }).to eq(["racun.pdf"])
    end
  end

  describe "team tasks" do
    fab!(:colleague) { Fabricate(:user, refresh_auto_groups: true) }
    fab!(:tasks) { Fabricate(:category, name: "IT-Tasks") }

    before do
      skip "discourse-assign is not installed" if !defined?(::Assignment)
      it_group.add(colleague)
      SiteSetting.robot_mcp_team_task_categories = tasks.id.to_s
    end

    def assign(topic, user)
      Fabricate(
        :topic_assignment,
        topic: topic,
        assigned_to: user,
        assigned_by_user: member,
        active: true,
      )
    end

    def team_tasks(user, args = {})
      structured(call(RobotMcp::Tools::TeamTasks, user, args))
    end

    it "lists topics assigned to the IT team and unassigned topics in task categories" do
      assigned = Fabricate(:topic, category: general, title: "Printer u Mostaru ne radi")
      Fabricate(:post, topic: assigned)
      assign(assigned, colleague)
      unassigned = Fabricate(:topic, category: tasks, title: "Kasa 971 se gasi sama")
      Fabricate(:post, topic: unassigned)
      elsewhere = Fabricate(:topic, category: general, title: "Nedodijeljena tema u opštem")
      closed = Fabricate(:topic, category: tasks, title: "Zatvorena tema iz taskova", closed: true)
      secret = Fabricate(:topic, category: hidden, title: "Skrivena dodijeljena tema")
      assign(secret, colleague)

      out = team_tasks(member)
      ids = out[:tasks].map { |t| t[:topic_id] }
      expect(ids).to include(assigned.id, unassigned.id)
      expect(ids).not_to include(elsewhere.id, closed.id, secret.id)
      row = out[:tasks].find { |t| t[:topic_id] == assigned.id }
      expect(row[:assigned_to]).to eq([colleague.username])
      expect(out[:tasks].find { |t| t[:topic_id] == unassigned.id }[:assigned_to]).to eq([])
    end

    it "filters by colleague and keywords" do
      mine = Fabricate(:topic, category: general, title: "Mikrotik VPN za Ilidžu")
      assign(mine, member)
      theirs = Fabricate(:topic, category: general, title: "Printer u Mostaru ne radi")
      assign(theirs, colleague)

      ids = team_tasks(member, { "username" => colleague.username })[:tasks].map { |t| t[:topic_id] }
      expect(ids).to eq([theirs.id])

      ids = team_tasks(member, { "keywords" => "mikrotik" })[:tasks].map { |t| t[:topic_id] }
      expect(ids).to eq([mine.id])
    end

    it "filters topics waiting on IT" do
      waiting = Fabricate(:topic, category: general, title: "Korisnik čeka odgovor IT-a")
      Fabricate(:post, topic: waiting, user: outsider)
      waiting.update!(last_post_user_id: outsider.id)
      assign(waiting, colleague)
      answered = Fabricate(:topic, category: general, title: "IT je zadnji odgovorio ovdje")
      Fabricate(:post, topic: answered, user: colleague)
      answered.update!(last_post_user_id: colleague.id)
      assign(answered, colleague)

      ids = team_tasks(member, { "waiting_on_it" => true })[:tasks].map { |t| t[:topic_id] }
      expect(ids).to include(waiting.id)
      expect(ids).not_to include(answered.id)
    end

    it "refuses colleagues outside the IT team and users outside it" do
      expect { team_tasks(member, { "username" => outsider.username }) }.to raise_error(
        DiscourseMcp::ToolError,
      )
      expect { team_tasks(outsider) }.to raise_error(DiscourseMcp::ToolError)
    end
  end
end
