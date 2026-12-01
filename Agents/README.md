# For AI coding agents

Instructions that make a coding agent build an iOS app on the kit, instead of
writing its own networking layer.

An agent asked to "make an iOS app for this Laravel API" will, left alone, write
`URLSession` code, store the token wherever is convenient, and handle a `401`
per request. It will also do it plausibly enough that someone who does not read
Swift cannot tell. These files put the kit, and the rules for using it, in front
of the agent before it writes the first line.

| File | What it is |
| --- | --- |
| [`laravel-mobile-kit/SKILL.md`](laravel-mobile-kit/SKILL.md) | The guide: hard rules, how to read the Laravel project, and the one right way to do each common task |
| [`AGENTS.snippet.md`](AGENTS.snippet.md) | A short block for a project's own agent instructions, pointing at the guide |

## Installing them in an app's repository

**Claude Code** — copy the skill folder; it is picked up by name and
description:

```sh
mkdir -p .claude/skills
cp -R path/to/swift-sdk/Agents/laravel-mobile-kit .claude/skills/
```

**Codex, Cursor, and other agents that read `AGENTS.md`** — copy the guide into
the repository and append the snippet to `AGENTS.md` (or `CLAUDE.md`,
`.cursor/rules`, whichever the tool reads), adjusting the path in it:

```sh
cp -R path/to/swift-sdk/Agents/laravel-mobile-kit docs/
cat path/to/swift-sdk/Agents/AGENTS.snippet.md >> AGENTS.md
```

Put them where the agent working on the **app** will find them. When the iOS
app and the Laravel API live in one repository, that is the repository root, so
the agent can read `routes/api.php` and the Form Requests as the guide tells it
to.

## Keeping the guide honest

Every Swift example in the guide has a counterpart in
[`Examples/Snippets`](../Examples/Snippets) (`AgentGuideSnippets.swift`), built
in CI. When a public API changes, that package stops compiling, and the guide is
fixed in the same change.
