# Security

## Reporting a problem

Please report security problems privately, not in a public issue.

Use GitHub's private reporting: open the **Security** tab of this repository and choose **Report a vulnerability**, or go straight to
https://github.com/kurx3/kiri/security/advisories/new

Say what the problem is, how to reproduce it, and which version of `kiri.lua` you used.

## What is covered

- `kiri.lua`
- `example.lua` and `tools/KiriWheel.cs`
- The documentation site at https://kiridocs.pages.dev/

## Keeping your copy safe

The install line downloads `kiri.lua` from this repository each time it runs. If you would rather not depend on that, save `kiri.lua` in your executor's workspace folder and load it with `readfile`, as the README shows.
