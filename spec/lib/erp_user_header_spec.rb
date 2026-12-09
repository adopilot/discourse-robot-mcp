# frozen_string_literal: true

describe RobotMcp::ErpUserHeader do
  fab!(:user) { Fabricate(:user, username: "analyst") }

  let(:erp_server) do
    AiMcpServer.new(id: 101, name: "ERP", url: "https://erp.example.test/mcp", enabled: true)
  end
  let(:other_server) do
    AiMcpServer.new(id: 102, name: "Other", url: "https://example.com/mcp", enabled: true)
  end

  def headers_for(server)
    DiscourseAi::Mcp::Client.new(server).send(:default_headers, session_id: nil)
  end

  before do
    SiteSetting.robot_mcp_enabled = true
    SiteSetting.robot_mcp_user_header_servers = "101"
  end

  it "is installed on the Discourse AI MCP client and tool" do
    expect(DiscourseAi::Mcp::Client.ancestors).to include(described_class::ClientPatch)
    expect(DiscourseAi::Agents::Tools::Mcp.ancestors).to include(described_class::ToolPatch)
  end

  it "adds X-Robot-User for configured servers while a user is set" do
    described_class.with_user("analyst") do
      expect(headers_for(erp_server)["X-Robot-User"]).to eq("analyst")
    end
  end

  it "never sends the username to servers that are not configured" do
    described_class.with_user("analyst") do
      expect(headers_for(other_server)).not_to have_key("X-Robot-User")
    end
  end

  it "sends nothing when no user is set (health checks, tool sync)" do
    expect(headers_for(erp_server)).not_to have_key("X-Robot-User")
  end

  it "clears the user after the block, even on errors" do
    expect { described_class.with_user("analyst") { raise "boom" } }.to raise_error("boom")
    expect(described_class.current).to be_nil
  end

  it "does nothing when the plugin is disabled" do
    SiteSetting.robot_mcp_enabled = false
    described_class.with_user("analyst") do
      expect(headers_for(erp_server)).not_to have_key("X-Robot-User")
    end
  end
end
