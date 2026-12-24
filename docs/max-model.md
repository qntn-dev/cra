# Max on Claude

This fork's own addition, on the branch `max-model-choice`. It is not sent to Cra's makers: Cra's rule is that
nothing leaves the Mac ([CONTRIBUTING.md](../CONTRIBUTING.md)), and with Claude chosen, what Max asks does.

Settings ▸ Max has a **Model** row under "Enable Max": Apple Intelligence (the default, Cra's own) or Claude. With
Claude, every Max feature asks the `claude` command-line program on this Mac, with the sign-in that program already
has. No key is stored in Cra. The line under the features then says that tab titles and page text go to Anthropic.

## How it works

- The choice is this Mac's: `defaults read <bundle id> maxModel` (`claude`, or absent for Apple Intelligence). It is
  not in `settings.json`, which syncs to Macs that may not have the program.
- `ClaudeCommand` (CraCore, `MaxModel.swift`) decides where the program can be, what it is started with and how its
  output is read. `MaxModel` (`Sources/Cra/Services/MaxModelRunner.swift`) starts it.
- One rule for every feature: the feature's own instructions become the system prompt, its prompt goes in on standard
  input, and its answer type's schema (`Answer.generationSchema`, minus Apple's `x-` keywords) is the `--json-schema`.
  The program's structured output is read back as `GeneratedContent`, so each feature gets the same type it gets from
  Apple's model and handles it with the code it already has.
- The program runs with no tools, no saved session and none of the user's Claude settings, memory files, commands or
  MCP servers, in an empty folder of Cra's own.
- Each feature's file has a short `if MaxModel.usesClaude { … }` before its Apple Intelligence call. They are
  additions, so Cra's own changes to those files merge without touching them.

## What differs from Apple Intelligence

- An answer takes about 2 to 3 seconds (measured with the `haiku` model, 24 Dec 2026), each one a new process.
- Answers arrive whole: Ask on Page and 5-Second Previews fill in at once instead of word by word.
- Requests are still cut to the size Apple's model takes, counted in bytes as before macOS 26.4.
- It needs macOS 26 or later: the answers' types are FoundationModels'.
- Every question uses the Claude plan the program is signed in to. Notify Me asks in the background for each page
  it watches.

## Tests

- `swift test --package-path Packages/CraCore --filter 'MaxModelChoiceTests|ClaudeCommandTests'`
- `scripts/test-max-model.sh`: the runner against a stand-in program; nothing leaves the Mac.
- `scripts/test-max-model.sh --real`: one text and one typed question to the real program, printed.
- `CRA_MAX_MODEL=claude` chooses Claude for a test copy and `CRA_MAX_CLAUDE=<path>` names the program.

## Keeping up with Cra

`main` of the fork stays equal to Cra's release. After `main` moves to a new release, merge it into
`max-model-choice` and run the tests above plus the Max harnesses (`scripts/test-tidy-*.sh`,
`scripts/test-ask-on-page-*.sh`, `scripts/test-link-summary-*.sh`, `scripts/test-page-watch.sh`).
