#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.9"
# dependencies = ["tomlkit>=0.12"]
# ///
"""Point Codex at a LiteLLM gateway by merging its provider and profiles into ~/.codex/config.toml.

Every other setting in the file (MCP servers, plugins, projects, ...) is kept. Press Enter at a prompt
to keep the current value, or the default below on a fresh config. Run with --test for a self-check.
"""

import getpass
import os
import shutil
import sys
import time
from pathlib import Path

import tomlkit

CONFIG = Path.home() / ".codex" / "config.toml"
DEFAULT_MODEL = "gpt-6.2-astra"
DEFAULT_EFFORT = "xhigh"
DEFAULT_PROFILES = {
    "terra": ("gpt-6.1-terra", "high"),
    "luna": ("gpt-6-luna", "medium"),
    "sol": ("gpt-6.2-sol", "low"),
    "astra": ("gpt-6.2-astra", "medium"),
}
INTERACTIVE = os.environ.get("DOTFILES_INTERACTIVE", "1") == "1" and sys.stdin.isatty()
CYAN, DIM, RESET = ("\033[36m", "\033[2m", "\033[0m") if sys.stdout.isatty() and not os.environ.get("NO_COLOR") else ("", "", "")


def ask(prompt, default, secret=False):
    default = str(default or "")
    if not INTERACTIVE:
        return default
    hint = "keep current" if secret and default else default
    label = f"{CYAN}?{RESET} {prompt}" + (f" {DIM}[{hint}]{RESET}" if hint else "") + ": "
    reply = getpass.getpass(label) if secret else input(label)
    return reply.strip() or default


def merge(dst, src):
    """Recursively copy src into dst, keeping keys and tables that src does not mention."""
    for key, value in src.items():
        if isinstance(value, dict) and isinstance(dst.get(key), dict):
            merge(dst[key], value)
        else:
            dst[key] = value


def table(doc, *keys):
    for key in keys:
        doc = doc.get(key) or {}
    return doc


def main():
    doc = tomlkit.parse(CONFIG.read_text()) if CONFIG.exists() else tomlkit.document()
    provider = table(doc, "model_providers", "litellm")

    base_url = ask("Codex LiteLLM base URL", provider.get("base_url") or os.environ.get("DOTFILES_GATEWAY_URL"))
    token = ask(
        "Codex LiteLLM token",
        provider.get("experimental_bearer_token") or os.environ.get("DOTFILES_GATEWAY_TOKEN"),
        secret=True,
    )
    update = {
        "model": ask("Default model", doc.get("model", DEFAULT_MODEL)),
        "model_reasoning_effort": ask("Default reasoning effort", doc.get("model_reasoning_effort", DEFAULT_EFFORT)),
        "model_provider": "litellm",
        "model_providers": {
            "litellm": {
                "name": "LiteLLM Gateway",
                "base_url": base_url,
                "experimental_bearer_token": token,
                "wire_api": "responses",
            }
        },
        "profiles": {},
    }
    for name, (model, effort) in DEFAULT_PROFILES.items():
        current = table(doc, "profiles", name)
        update["profiles"][name] = {
            "model": ask(f"Model for profile '{name}'", current.get("model", model)),
            "model_provider": "litellm",
            "model_reasoning_effort": str(current.get("model_reasoning_effort", effort)),
        }
    merge(doc, update)

    CONFIG.parent.mkdir(parents=True, exist_ok=True)
    if CONFIG.exists():
        backup = CONFIG.with_name(f"config.toml.bak.{time.strftime('%Y%m%d%H%M%S')}")
        shutil.copy2(CONFIG, backup)
        print(f"Backed up {CONFIG} to {backup}")
    # The file holds the gateway token, so only the owner may read it.
    fd = os.open(CONFIG, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        f.write(tomlkit.dumps(doc))
    os.chmod(CONFIG, 0o600)
    print(f"Wrote {CONFIG} (profiles: {', '.join(DEFAULT_PROFILES)}; use `codex --profile <name>`)")


def test():
    doc = tomlkit.parse('model = "old"\n\n[model_providers.other]\nname = "o"\n\n[mcp_servers.x]\ncommand = "x"\n')
    merge(doc, {"model": "new", "model_providers": {"litellm": {"name": "L"}}, "profiles": {"sol": {"model": "s"}}})
    out = tomlkit.parse(tomlkit.dumps(doc))
    assert out["model"] == "new"
    assert out["model_providers"]["other"]["name"] == "o", "kept other providers"
    assert out["model_providers"]["litellm"]["name"] == "L"
    assert out["mcp_servers"]["x"]["command"] == "x", "kept unrelated tables"
    assert out["profiles"]["sol"]["model"] == "s"
    print("ok")


if __name__ == "__main__":
    test() if sys.argv[1:] == ["--test"] else main()
