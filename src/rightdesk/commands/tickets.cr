require "athena-console"
require "json"
require "uri"
require "../client"

module RightDesk
  # Tickets are addressed by their number (the "#2407" in the web and in emails).
  def self.print_ticket_line(output : ACON::Output::Interface, t : JSON::Any) : Nil
    flags = t["spam"]?.try(&.as_bool?) ? "\tspam" : ""
    output.puts "#{t["number"]?}\t#{t["state"]?.try(&.as_s?)}\t#{t["subject"]?.try(&.as_s?)}#{flags}"
  end

  def self.print_ticket_result(input : ACON::Input::Interface, output : ACON::Output::Interface, resp : Client::Response) : ACON::Command::Status
    if input.option("json", Bool)
      output.puts resp.body
    elsif t = JSON.parse(resp.body)["ticket"]?
      print_ticket_line(output, t)
    else
      output.puts resp.body
    end
    ACON::Command::Status::SUCCESS
  end

  def self.ticket_path(input : ACON::Input::Interface, action : String = "") : String
    number = id_argument!(input, "number")
    "/api/v1/tickets/#{number}#{action.empty? ? "" : "/#{action}"}"
  end

  @[ACONA::AsCommand("tickets:list", description: "List tickets (newest first)")]
  class TicketsListCommand < ACON::Command
    include JSONOption

    protected def configure : Nil
      TicketsListCommand.add_json_option(self)
      self
        .option("state", nil, ACON::Input::Option::Value[:required], "new, open, pending, or closed")
        .option("spam", nil, ACON::Input::Option::Value[:none], "Only tickets marked as spam")
        .option("no-spam", nil, ACON::Input::Option::Value[:none], "Leave out tickets marked as spam")
        .option("search", "s", ACON::Input::Option::Value[:required], "Subject, number, or email address")
        .option("page", nil, ACON::Input::Option::Value[:required], "Page number (default 1)")
        .option("limit", nil, ACON::Input::Option::Value[:required], "Results per page (max 100)")
    end

    protected def execute(input : ACON::Input::Interface, output : ACON::Output::Interface) : ACON::Command::Status
      params = URI::Params.build do |form|
        {"state" => "state", "search" => "q", "page" => "page", "limit" => "per_page"}.each do |opt, key|
          if v = input.option(opt).to_s.presence
            form.add(key, v)
          end
        end
        form.add("spam", "true") if input.option("spam", Bool)
        form.add("spam", "false") if input.option("no-spam", Bool)
      end

      resp = RightDesk::Client.get("/api/v1/tickets", params)
      return RightDesk.fail("tickets:list", resp, json?(input)) unless resp.success?

      if json?(input)
        output.puts resp.body
        return ACON::Command::Status::SUCCESS
      end

      parsed = JSON.parse(resp.body)
      (parsed["tickets"]?.try(&.as_a?) || [] of JSON::Any).each { |t| RightDesk.print_ticket_line(output, t) }
      if meta = parsed["meta"]?
        output.puts ""
        output.puts "#{meta["total_count"]?} tickets — page #{meta["current_page"]?}/#{meta["total_pages"]?}"
      end
      ACON::Command::Status::SUCCESS
    rescue ex
      STDERR.puts "tickets:list failed: #{ex.message}"
      RightDesk.exit_code = 1
      ACON::Command::Status::FAILURE
    end
  end

  @[ACONA::AsCommand("tickets:get", description: "Show a ticket and its thread by number")]
  class TicketsGetCommand < ACON::Command
    include JSONOption

    protected def configure : Nil
      TicketsGetCommand.add_json_option(self)
      self.argument("number", :required, "ticket number")
    end

    protected def execute(input : ACON::Input::Interface, output : ACON::Output::Interface) : ACON::Command::Status
      resp = RightDesk::Client.get(RightDesk.ticket_path(input))
      return RightDesk.fail("tickets:get", resp, json?(input)) unless resp.success?

      if json?(input)
        output.puts resp.body
        return ACON::Command::Status::SUCCESS
      end

      t = JSON.parse(resp.body)["ticket"]
      output.puts "##{t["number"]?} #{t["subject"]?.try(&.as_s?)}"
      tags = t["tags"]?.try(&.as_a?).try(&.join(", ")) || ""
      output.puts "state: #{t["state"]?}  spam: #{t["spam"]?}  assignee: #{t["assignee"]?.try(&.as_s?) || "-"}  tags: #{tags.empty? ? "-" : tags}"
      (t["thread"]?.try(&.as_a?) || [] of JSON::Any).each do |item|
        output.puts ""
        output.puts "--- #{item["type"]?} #{item["at"]?} #{item["from"]?.try(&.as_s?)}"
        output.puts item["body"]?.try(&.as_s?).to_s.strip
      end
      ACON::Command::Status::SUCCESS
    rescue ex : UsageError
      RightDesk.usage_fail("tickets:get", ex.message.to_s)
    rescue ex
      STDERR.puts "tickets:get failed: #{ex.message}"
      RightDesk.exit_code = 1
      ACON::Command::Status::FAILURE
    end
  end

  @[ACONA::AsCommand("tickets:reply", description: "Email a reply to the customer (requires --yes), or add an internal --note")]
  class TicketsReplyCommand < ACON::Command
    include JSONOption

    protected def configure : Nil
      TicketsReplyCommand.add_json_option(self)
      self.argument("number", :required, "ticket number")
      self.option("body", nil, ACON::Input::Option::Value[:required], "Plain text (default: read standard input)")
      self.option("note", nil, ACON::Input::Option::Value[:none], "Add an internal note; do not email the customer")
      self.option("yes", "y", ACON::Input::Option::Value[:none], "Confirm the email to the customer (required without --note)")
    end

    protected def execute(input : ACON::Input::Interface, output : ACON::Output::Interface) : ACON::Command::Status
      path = RightDesk.ticket_path(input, "reply")
      body = input.option("body").to_s
      body = STDIN.gets_to_end if body.empty? && !STDIN.tty?
      return RightDesk.usage_fail("tickets:reply", "--body is required") if body.strip.empty?

      note = input.option("note", Bool)
      unless note || input.option("yes", Bool)
        return RightDesk.usage_fail("tickets:reply", "refusing to email the customer without --yes")
      end

      resp = RightDesk::Client.post(path, {"content" => body, "note" => note}.to_json)
      return RightDesk.fail("tickets:reply", resp, json?(input)) unless resp.success?
      RightDesk.print_ticket_result(input, output, resp)
    rescue ex : UsageError
      RightDesk.usage_fail("tickets:reply", ex.message.to_s)
    rescue ex
      STDERR.puts "tickets:reply failed: #{ex.message}"
      RightDesk.exit_code = 1
      ACON::Command::Status::FAILURE
    end
  end

  @[ACONA::AsCommand("tickets:close", description: "Close a ticket")]
  class TicketsCloseCommand < ACON::Command
    include JSONOption

    protected def configure : Nil
      TicketsCloseCommand.add_json_option(self)
      self.argument("number", :required, "ticket number")
    end

    protected def execute(input : ACON::Input::Interface, output : ACON::Output::Interface) : ACON::Command::Status
      resp = RightDesk::Client.patch(RightDesk.ticket_path(input, "close"))
      return RightDesk.fail("tickets:close", resp, json?(input)) unless resp.success?
      RightDesk.print_ticket_result(input, output, resp)
    rescue ex : UsageError
      RightDesk.usage_fail("tickets:close", ex.message.to_s)
    rescue ex
      STDERR.puts "tickets:close failed: #{ex.message}"
      RightDesk.exit_code = 1
      ACON::Command::Status::FAILURE
    end
  end

  @[ACONA::AsCommand("tickets:spam", description: "Mark a ticket as spam")]
  class TicketsSpamCommand < ACON::Command
    include JSONOption

    protected def configure : Nil
      TicketsSpamCommand.add_json_option(self)
      self.argument("number", :required, "ticket number")
    end

    protected def execute(input : ACON::Input::Interface, output : ACON::Output::Interface) : ACON::Command::Status
      resp = RightDesk::Client.patch(RightDesk.ticket_path(input, "spam"))
      return RightDesk.fail("tickets:spam", resp, json?(input)) unless resp.success?
      RightDesk.print_ticket_result(input, output, resp)
    rescue ex : UsageError
      RightDesk.usage_fail("tickets:spam", ex.message.to_s)
    rescue ex
      STDERR.puts "tickets:spam failed: #{ex.message}"
      RightDesk.exit_code = 1
      ACON::Command::Status::FAILURE
    end
  end
end
