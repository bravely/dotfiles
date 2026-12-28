# pstack model configuration. One line per role. Delete a line to fall back to the skill default.
# `inherit-parent` or `auto` as a value: the role runs on the parent chat model (omit Task `model`). Alias entries in a panel list still count toward its fan-out.
# budget: large (xhigh)
# Managed by dotfiles (private_dot_claude/rules/pstack-models.md). Copy a /setup-pstack change back there, or the next chezmoi apply undoes it.
# A gpt-* or gemini-* entry is an outside seat. Before starting a panel that has one, load the `pstack-outside-seats` skill: it runs through pstack-seat, not the Agent tool.
feature, refactoring: sonnet xhigh
bug-fix: opus xhigh
perf-issue: opus xhigh
hillclimb: sonnet xhigh
judgment and prose: opus xhigh
hardest tasks: opus xhigh
how explorer: sonnet xhigh
how explainer: opus xhigh
why investigators: sonnet xhigh
why synthesizer: opus xhigh
reflect tooling: sonnet xhigh
reflect judgment, divergent, synthesizer: opus xhigh
arena runners: opus xhigh, gpt-6.2-sol, gemini-4-neon-xhigh
arena cross-judge pool: gpt-6.2-sol, gemini-4-neon-xhigh, sonnet xhigh, fable xhigh
swarm workers: sonnet xhigh
architect runners: opus xhigh, sonnet xhigh
interrogate reviewers: opus xhigh, gpt-6.2-sol, gemini-4-neon-xhigh
