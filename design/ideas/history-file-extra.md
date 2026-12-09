# `HistoryFile` saves a message's `extra`

Status: **waiting for pikuri's next release** (filed 2026-12-09). pikuri's `master` grew
`extra`, a host-owned `Hash{String => Object}` on `Tool::Result`, `Event::ToolResult` and
`History::Message` (`pikuri:D_message_extra`); the workshop takes pikuri from rubygems only, so
this waits for the release that ships it. Puri's hand-off buttons are its first user: Puri saves
through `Conversations::Store`, so until this lands, a hand-off's URI is live-only.

## The change

In `pikuri-conversations`' `HistoryFile`:

- `message_to_h` writes `'extra'` unless it is empty, as a `nil` `summary` is not written, so a
  file without hand-offs is the same bytes as today's.
- `message_from_h` reads it back, absent as `{}`, an `Error` unless a Hash. Nothing deeper:
  a JSON object's keys are Strings already, and its values are JSON's. The deep check is
  pikuri's, in `Tool::Result.new`, where a tool writes it.
- The doc comment names the `'extra'` key; the CHANGELOG gets its one sentence; `VERSION`
  stays `1`, since an added optional key is not a bump.
- The spec "serializes every History::Message field" pins `History::Message.members`, so it goes
  red on the release that adds `extra`: that is the reminder, not a bug.

## Beside it

- `pikuri-webui`'s `HistoryReplay` synthesizes an `Event::ToolResult` per tool message; it
  should pass `extra: m.extra`, so a host draws from the same value live and on replay. Its own
  repo; and `history-replay.md`, if one shared replay comes, inherits the same line.
