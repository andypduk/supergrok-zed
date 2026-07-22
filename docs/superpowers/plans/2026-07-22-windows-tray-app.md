# Windows Tray App Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship a Windows tray app + connector Task Scheduler support with feature parity to the macOS menu bar app.

**Architecture:** Python connector gains platform paths + env-file loading + `install-windows-task`. `SuperGrokZedWindows/` is a pystray + tkinter tray app that stores secrets in Credential Manager (`keyring`) and manages a per-user Task Scheduler task.

**Tech Stack:** Python 3.12, FastAPI connector (existing), pystray, Pillow, keyring, tkinter, uv, Task Scheduler XML.

## Status

Implemented on 2026-07-22 (see design spec `docs/superpowers/specs/2026-07-22-windows-tray-app-design.md`).

- [x] Platform paths + env-file credential load
- [x] Windows Task Scheduler CLI + XML renderer
- [x] Tray app (Start/Stop, settings, OAuth PKCE, API key)
- [x] Bundle / run PowerShell scripts
- [x] Tests (connector + Windows app unit tests)
- [x] README documentation
