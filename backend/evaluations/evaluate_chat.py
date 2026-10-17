#!/usr/bin/env python3
"""Run reproducible multi-turn live GPT-6 Luna/low evaluations (uses API credits)."""
import argparse
import json
from pathlib import Path
from app.assistant.graph import ChatAgent
from app.assistant.service import AssistantService
from app.assistant.config import REPO_ROOT

SCENARIOS = json.loads(Path(__file__).with_name("chat-scenarios.json").read_text())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--scenario", choices=[*SCENARIOS, "all"], default="all")
    parser.add_argument("--output", type=Path, default=REPO_ROOT / "artifacts/chat/evaluation.json")
    args = parser.parse_args()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    service = AssistantService(path=args.output.with_suffix(".sqlite3"))
    report = {"model": "gpt-6-luna", "reasoning": "low", "scenarios": {}, "failures": []}
    try:
        for name in SCENARIOS if args.scenario == "all" else [args.scenario]:
            owner = "eval-" + name
            chat = service.storage.create(owner)["id"]
            turns = []
            for index, prompt in enumerate(SCENARIOS[name]):
                message_id, _ = service.storage.accept(owner, chat, prompt, str(index))
                try:
                    result = ChatAgent(service.domain, owner, chat).run(service.storage.snapshot(owner, chat)["messages"])
                    if name != "general" and not result.get("document"):
                        raise AssertionError("Interactive request returned no UI")
                    service.storage.finish(owner, chat, message_id, result=result)
                    turn = {"prompt": prompt, "result": result, "valid": True}
                    turns.append(turn)
                    print(json.dumps({"scenario": name, "turn": index + 1, "valid": True, "metrics": result["metrics"]}), flush=True)
                except Exception as error:
                    service.storage.finish(owner, chat, message_id, error="Evaluation failed")
                    report["failures"].append({"scenario": name, "turn": index + 1, "errorType": type(error).__name__, "error": str(error)[:600],
                                               "diagnostics": getattr(error, "diagnostics", [])})
                    print(json.dumps({"scenario": name, "turn": index + 1, "valid": False, "errorType": type(error).__name__}), flush=True)
                    break
                finally:
                    report["scenarios"][name] = {"owner": owner, "conversationId": chat, "turns": turns}
                    args.output.write_text(json.dumps(report, indent=2, ensure_ascii=False))
    finally:
        service.close()
    if report["failures"]:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
