# Bunjang seller-center runner

This helper is controlled by Flutter over a one-command JSONL pipe. It uses the
locally installed Google Chrome and never reads the user's normal Chrome
profile. The returned Playwright storage state is encrypted by the Flutter
service with Windows DPAPI CurrentUser.

In a packaged Windows app, the pinned browser-control dependency is prepared
automatically under `%LOCALAPPDATA%\\NinetyNineSeller\\runtime\\` on first use.
For local development it can also be installed ahead of time:

```powershell
npm ci --prefix tool/bunjang_rpa --ignore-scripts
```

The runner deliberately does not bypass login challenges, CAPTCHA, OTP,
seller-center limits, or policy errors. A mass upload only reaches the final
button when the Flutter request contains an explicit confirmation.
