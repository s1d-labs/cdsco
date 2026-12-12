import json
import pytest
from tools import fetch_files as ff


def test_todo_retries_only_server_errors(tmp_path, monkeypatch):
    files = tmp_path / "files.jsonl"
    files.write_text("\n".join(json.dumps(x) for x in [
        {"num_id": "1", "tag": "files-00"}, {"num_id": "2", "error": "no file path (HTTP 503)"},
        {"num_id": "3", "error": "HTTP 404"}]) + "\n")
    docs = tmp_path / "data" / "documents"; docs.mkdir(parents=True)
    (docs / "S.jsonl").write_text("".join(json.dumps({"num_id": n}) + "\n" for n in "1234"))
    monkeypatch.setattr(ff, "FILES", files); monkeypatch.setattr(ff, "ROOT", tmp_path)
    monkeypatch.setattr(ff.family, "DOC_SECTIONS", ["S"]); monkeypatch.setattr(ff.family, "FILES_SKIP", set())
    assert [d["num_id"] for d in ff.todo()] == ["2", "4"]
    ff.write_lines([{"num_id": "2", "tag": "files-00"}])
    got = [json.loads(x) for x in files.read_text().splitlines()]
    assert [x["num_id"] for x in got] == ["1", "3", "2"] and "error" not in got[-1]


def test_stops_after_five_server_errors(monkeypatch):
    monkeypatch.setattr(ff, "_5xx", 0)
    for _ in range(4):
        ff.check(503, "u")
    ff.check(200, "u")                      # an answer resets the count
    for _ in range(4):
        ff.check(502, "u")
    with pytest.raises(SystemExit):
        ff.check(503, "u")
    with pytest.raises(SystemExit):
        ff.check(429, "u")
