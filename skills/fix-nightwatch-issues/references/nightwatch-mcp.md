# Nightwatch MCP mechanics

Use the Nightwatch MCP tools. If they are not loaded, discover them first.

## Issue tools

1. `list_applications`: gives the application id.
2. `list_environments`: gives every environment's id.
3. `list_issues`: the working set. Call it once per environment with that `environment_id`
   and status `open`, sorted by last seen, and keep the id beside each issue. A list read
   without `environment_id` mixes environments and hides which one an issue belongs to.
4. `get_issue`: one issue's stack trace, code context, occurrence stats, and execution
   context. Pass the `environment_id` of the list the issue came from. Step 2's `file:line` (Classify each group) comes from here.
5. `add_issue_comment`: the comment step 4 (Resolve in Nightwatch) writes, with the root cause and the fix sha,
   or with what unblocks an issue that stays open.
6. `update_issue`: sets the status. Step 4 sets `resolved`, after the comment.

## An issue that will not load

A `get_issue` that errors ("Server Error") or is too large to read is a problem with
that one issue's payload, not with the environment. Retry it once at most. Do not walk
the `list_environments` ids through `environment_id`: an issue lives only in the
environments its own `get_issue` lists, and any other id returns "Environment … not
found for this issue". Work from its `list_issues` summary instead.
