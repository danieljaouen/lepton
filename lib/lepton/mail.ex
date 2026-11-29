defmodule Lepton.Mail do
  @moduledoc """
  Sending mail (`sendmail`): a message is handed to your mail provider's
  server (SMTP), as msmtp does, which delivers it. The settings are
  `~/.config/lepton/mail`, else the system's `/etc/lepton/mail`, a line
  each (`#` comments):

      host smtp.fastmail.com
      port 465
      tls on
      user me@example.com
      password an-app-password
      from me@example.com
      name Me

  `tls`: `on` (TLS from the start, port 465), `starttls` (port 587, the
  default) or `off` (port 25, nothing encrypted: only for a server on
  your own network). Without `port`, the one for `tls`; without `tls`,
  `on` for port 465, else `starttls`. `from` is the address mail comes
  from; `name` the name with it. Keep the file readable only by you
  (`chmod 600`): it holds the password; `sendmail` warns when it isn't.
  """

  @doc "The settings files `ctx` uses, in order."
  def files(ctx), do: [Path.join(Lepton.Ctx.home(ctx), ".config/lepton/mail"), "/etc/lepton/mail"]

  @doc "The settings: `{:ok, map, file}` or `{:error, why}`."
  def config(ctx, files \\ nil) do
    case Enum.find(files || files(ctx), &File.regular?/1) do
      nil ->
        {:error, "no mail server set up: put its settings in ~/.config/lepton/mail (man sendmail)"}

      file ->
        case File.read(file) do
          {:ok, text} -> {:ok, parse(text), file}
          {:error, why} -> {:error, "#{file}: #{:file.format_error(why)}"}
        end
    end
  end

  @doc "Parse a settings file's text."
  def parse(text) do
    kv =
      for line <- String.split(text, "\n"),
          line = String.trim(line),
          line != "" and not String.starts_with?(line, "#"),
          [k | v] = String.split(line, ~r/\s+/, parts: 2),
          into: %{},
          do: {String.downcase(k), String.trim(Enum.join(v))}

    port = case Integer.parse(kv["port"] || "") do
      {p, ""} -> p
      _ -> nil
    end

    tls =
      case kv["tls"] do
        v when v in ["on", "yes", "ssl", "tls"] -> :on
        v when v in ["off", "no", "none"] -> :off
        "starttls" -> :starttls
        _ -> if port == 465, do: :on, else: :starttls
      end

    %{
      host: kv["host"],
      port: port || %{on: 465, starttls: 587, off: 25}[tls],
      tls: tls,
      user: kv["user"],
      password: kv["password"],
      from: kv["from"],
      name: kv["name"]
    }
  end

  @doc """
  Get a message ready: its headers and body apart, `From` (with `name`),
  `Date` and `Message-ID` added when missing, `Bcc` taken out, lines
  ending in CRLF. Returns `{headers_list, message_text}`; `headers_list`
  is `[{name, value}]` as they were (Bcc included), for `-t`.
  """
  def prepare(text, from, name, now \\ DateTime.utc_now()) do
    text = text |> String.replace("\r\n", "\n") |> String.replace("\r", "\n")
    {head, body} =
      case String.split(text, "\n\n", parts: 2) do
        [h, b] -> if header_block?(h), do: {h, b}, else: {"", text}
        [h] -> if header_block?(h), do: {h, ""}, else: {"", text}
      end

    headers = parse_headers(head)
    has = fn n -> Enum.any?(headers, fn {k, _} -> String.downcase(k) == n end) end
    domain = from |> String.split("@") |> List.last()

    added =
      if(has.("from"), do: [], else: [{"From", if(name, do: "#{quote_name(name)} <#{from}>", else: from)}]) ++
        if(has.("date"), do: [], else: [{"Date", rfc2822(now)}]) ++
        if(has.("message-id"), do: [], else: [{"Message-ID", "<#{Base.encode32(:crypto.strong_rand_bytes(10), case: :lower, padding: false)}.#{System.os_time(:second)}@#{domain}>"}])

    kept = Enum.reject(headers, fn {k, _} -> String.downcase(k) == "bcc" end)
    head_text = Enum.map_join(added ++ kept, "", fn {k, v} -> "#{k}: #{v}\n" end)
    message = (head_text <> "\n" <> body) |> String.replace("\n", "\r\n")
    {headers, message}
  end

  defp header_block?(h), do: h != "" and Enum.all?(String.split(h, "\n"), &(&1 =~ ~r/^[!-9;-~]+:/ or &1 =~ ~r/^[ \t]/))

  # Name: value lines, folded lines joined (value as written).
  defp parse_headers(""), do: []

  defp parse_headers(head) do
    head
    |> String.split("\n")
    |> Enum.reduce([], fn
      <<c, _::binary>> = cont, [{k, v} | rest] when c in [?\s, ?\t] -> [{k, v <> "\n" <> cont} | rest]
      line, acc ->
        [k, v] = String.split(line, ":", parts: 2)
        [{k, String.trim_leading(v)} | acc]
    end)
    |> Enum.reverse()
  end

  @doc "The addresses in To, Cc and Bcc (for `-t`)."
  def header_recipients(headers) do
    for {k, v} <- headers, String.downcase(k) in ["to", "cc", "bcc"], a <- addresses(v), do: a
  end

  @doc ~S'Addresses in a header value: `"A, B" <a@x>, b@y` -> `["a@x", "b@y"]`.'
  def addresses(value) do
    value
    |> String.replace(~r/"(?:[^"\\]|\\.)*"/, "\"\"")
    |> String.replace(~r/\([^)]*\)/, "")
    |> String.split(",")
    |> Enum.map(fn part ->
      case Regex.run(~r/<([^>]*)>/, part) do
        [_, a] -> String.trim(a)
        nil -> String.trim(part)
      end
    end)
    |> Enum.filter(&String.contains?(&1, "@"))
  end

  defp quote_name(name) do
    if name =~ ~r/^[A-Za-z0-9 !#$%&'*+\/=?^_`{|}~.-]+$/, do: name, else: "\"" <> String.replace(name, ~r/(["\\])/, "\\\\\\1") <> "\""
  end

  @doc """
  Send `text` (a message) for `ctx` (`sendmail` and `mail`): to `rcpts`,
  and with `headers: true` to its To, Cc and Bcc too. `opts`: `:from`,
  `:name`, `:verbose`, `:who` (the command's name, for messages).
  Problems go to `ctx`'s standard error. Returns the exit status:
  0 sent, 64 no recipients, 69 refused, 75 not this time, 78 no settings.
  """
  def deliver(ctx, text, rcpts, opts) do
    who = opts[:who] || "sendmail"
    err = &Lepton.IO.err(ctx, who <> ": " <> &1)

    with {:ok, cfg, file} <- config(ctx),
         true <- (cfg.host not in [nil, ""]) || {:error, "#{file} names no server: a \"host\" line (man sendmail)"} do
      if cfg.password && match?({:ok, %{mode: m}} when Bitwise.band(m, 0o077) != 0, File.stat(file)),
        do: err.("warning: #{file} holds a password and others can read it (chmod 600 #{file})")

      host = Lepton.Sys.hostname()
      from = opts[:from] || cfg.from || "#{ctx.user || "root"}@#{host}"
      {headers, message} = prepare(text, from, opts[:name] || cfg.name)
      rcpts = Enum.uniq(rcpts ++ if(opts[:headers], do: header_recipients(headers), else: []))
      log = if opts[:verbose], do: &Lepton.IO.err(ctx, &1), else: nil

      if rcpts == [] do
        err.("no recipients: name them, or -t to take them from the message's To, Cc and Bcc")
        64
      else
        smtp = [host: cfg.host, port: cfg.port, tls: cfg.tls, user: cfg.user, password: cfg.password, env: ctx.env, helo: host, log: log]

        case Lepton.Mail.SMTP.send(smtp, from, rcpts, message) do
          :ok -> 0
          {:partial, refused} -> for({r, why} <- refused, do: err.("#{r}: refused: #{why}")); 0
          {:error, :temporary, why} -> err.("not sent (try again later): #{why}"); 75
          {:error, :permanent, why} -> err.("not sent: #{why}"); 69
        end
      end
    else
      {:error, why} ->
        err.(why)
        78
    end
  end

  @doc """
  A message to send (`mail`): `:to`, `:cc`, `:bcc` (address lists),
  `:subject`, `:body` (text) and `:attachments` (`[{name, content_type,
  bytes}]`). Plain UTF-8 text; with attachments, MIME's multipart/mixed,
  each file in base64. A subject that isn't ASCII is encoded (RFC 2047).
  """
  def compose(m) do
    body = m[:body] || ""
    body = if body == "" or String.ends_with?(body, "\n"), do: body, else: body <> "\n"

    head =
      [{"To", Enum.join(m[:to] || [], ", ")}, {"Cc", Enum.join(m[:cc] || [], ", ")}, {"Bcc", Enum.join(m[:bcc] || [], ", ")}]
      |> Enum.reject(fn {_, v} -> v == "" end)
      |> Kernel.++([{"Subject", encode_word(m[:subject] || "")}, {"MIME-Version", "1.0"}])

    {content_head, content} =
      case m[:attachments] || [] do
        [] ->
          {[{"Content-Type", "text/plain; charset=utf-8"}, {"Content-Transfer-Encoding", "8bit"}], body}

        files ->
          boundary = "lepton-" <> Base.encode32(:crypto.strong_rand_bytes(10), case: :lower, padding: false)
          text = "--#{boundary}\nContent-Type: text/plain; charset=utf-8\nContent-Transfer-Encoding: 8bit\n\n#{body}\n"

          parts =
            for {name, type, bytes} <- files do
              b64 = bytes |> Base.encode64() |> chunk(76) |> Enum.join("\n")
              "--#{boundary}\nContent-Type: #{type}; name=#{param(name)}\nContent-Disposition: attachment; filename=#{param(name)}\nContent-Transfer-Encoding: base64\n\n#{b64}\n"
            end

          {[{"Content-Type", "multipart/mixed; boundary=\"#{boundary}\""}], text <> Enum.join(parts) <> "--#{boundary}--\n"}
      end

    Enum.map_join(head ++ content_head, "", fn {k, v} -> "#{k}: #{v}\n" end) <> "\n" <> content
  end

  @doc "A header's text, encoded when it isn't plain ASCII (`=?UTF-8?B?...?=` words)."
  def encode_word(text) do
    if text =~ ~r/^[\x20-\x7e]*$/ do
      text
    else
      # (each encoded word at most 75 characters: about 45 bytes of text)
      text
      |> String.graphemes()
      |> Enum.chunk_while("", fn g, acc -> if byte_size(acc <> g) > 45, do: {:cont, acc, g}, else: {:cont, acc <> g} end, fn acc -> {:cont, acc, ""} end)
      |> Enum.map_join("\n ", &("=?UTF-8?B?" <> Base.encode64(&1) <> "?="))
    end
  end

  # A file's name as a MIME parameter: quoted, or RFC 2231's form when it isn't ASCII.
  defp param(name) do
    if name =~ ~r/^[\x20-\x7e]*$/,
      do: "\"" <> String.replace(name, ~r/(["\\])/, "\\\\\\1") <> "\"",
      else: "\"" <> encode_word(name) <> "\""
  end

  defp chunk(s, n) when byte_size(s) <= n, do: [s]
  defp chunk(s, n), do: [binary_part(s, 0, n) | chunk(binary_part(s, n, byte_size(s) - n), n)]

  @doc "A date as mail has it: `Sun, 29 Nov 2026 14:02:00 +0000` (the local time and its offset)."
  def rfc2822(utc) do
    local = utc |> DateTime.to_naive() |> NaiveDateTime.to_erl() |> :calendar.universal_time_to_local_time() |> NaiveDateTime.from_erl!()
    offset = NaiveDateTime.diff(local, DateTime.to_naive(utc), :second) |> div(60)
    sign = if offset < 0, do: "-", else: "+"
    hh = abs(offset) |> div(60) |> Integer.to_string() |> String.pad_leading(2, "0")
    mm = abs(offset) |> rem(60) |> Integer.to_string() |> String.pad_leading(2, "0")
    Calendar.strftime(local, "%a, %d %b %Y %H:%M:%S ") <> sign <> hh <> mm
  rescue
    _ -> Calendar.strftime(utc, "%a, %d %b %Y %H:%M:%S +0000")
  end
end
