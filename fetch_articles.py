#!/usr/bin/env python3
"""Скачать артикулы из Google-таблицы в локальный кэш для DocFiller."""

from __future__ import annotations

import argparse
import configparser
import os
import sys
import time
from pathlib import Path

from google.oauth2.service_account import Credentials
from googleapiclient.discovery import build
from googleapiclient.errors import HttpError

ROOT = Path(__file__).resolve().parent
SCOPES = ["https://www.googleapis.com/auth/spreadsheets.readonly"]
RETRY_STATUSES = {429, 500, 502, 503, 504}


def load_config(path: Path) -> configparser.ConfigParser:
    cfg = configparser.ConfigParser()
    if not path.is_file():
        raise FileNotFoundError(f"нет файла настроек: {path}")
    cfg.read(path, encoding="utf-8")
    return cfg


def resolve_credentials(cfg: configparser.ConfigParser, override: str | None) -> Path:
    candidates = []
    if override:
        candidates.append(Path(override))
    env = os.environ.get("GOOGLE_APPLICATION_CREDENTIALS")
    if env:
        candidates.append(Path(env))
    raw = cfg.get("google", "credentials", fallback="credentials.json")
    cred_path = Path(raw)
    if not cred_path.is_absolute():
        cred_path = ROOT / cred_path
    candidates.append(cred_path)
    for item in candidates:
        if item.is_file():
            return item
    raise FileNotFoundError(
        "не найден ключ сервисного аккаунта. Положите credentials.json рядом со скриптом "
        "или задайте GOOGLE_APPLICATION_CREDENTIALS"
    )


def column_letter(raw: str) -> str:
    value = raw.strip().upper()
    if value.isdigit():
        n = int(value)
        if n < 1:
            raise ValueError("номер колонки должен быть >= 1")
        letters = ""
        while n:
            n, rem = divmod(n - 1, 26)
            letters = chr(65 + rem) + letters
        return letters
    if not value.isalpha():
        raise ValueError(f"непонятная колонка: {raw}")
    return value


def fetch_column(spreadsheet_id: str, sheet: str, column: str, creds_path: Path) -> list[str]:
    creds = Credentials.from_service_account_file(str(creds_path), scopes=SCOPES)
    service = build("sheets", "v4", credentials=creds, cache_discovery=False)
    rng = f"'{sheet}'!{column}:{column}"
    last_error: Exception | None = None
    for attempt in range(1, 6):
        try:
            result = (
                service.spreadsheets()
                .values()
                .get(
                    spreadsheetId=spreadsheet_id,
                    range=rng,
                    valueRenderOption="FORMATTED_VALUE",
                    majorDimension="ROWS",
                )
                .execute()
            )
            rows = result.get("values", [])
            return [str(row[0]).strip() for row in rows if row and str(row[0]).strip()]
        except HttpError as exc:
            last_error = exc
            status = getattr(exc.resp, "status", None)
            if status == 401:
                raise
            if status not in RETRY_STATUSES or attempt == 5:
                raise
            time.sleep(min(2 ** attempt, 16))
        except (TimeoutError, OSError) as exc:
            last_error = exc
            if attempt == 5:
                raise
            time.sleep(min(2 ** attempt, 16))
    raise RuntimeError(f"не удалось прочитать таблицу: {last_error}")


def normalize_articles(raw: list[str], pad_width: int, skip_duplicates: bool) -> tuple[list[str], list[str]]:
    articles: list[str] = []
    skipped: list[str] = []
    seen: set[str] = set()
    for item in raw:
        digits = item.replace(" ", "")
        if not digits.isdigit():
            skipped.append(item)
            continue
        if pad_width > 0:
            digits = digits.zfill(pad_width)
        if skip_duplicates and digits in seen:
            continue
        seen.add(digits)
        articles.append(digits)
    return articles, skipped


def ean13(article: str, prefix: str, suffix: str) -> str:
    body = f"{prefix}{article}{suffix}"
    if len(body) != 12 or not body.isdigit():
        raise ValueError(f"для EAN-13 нужно 12 цифр, получилось {body!r} из артикула {article}")
    total = 0
    for index, char in enumerate(body, start=1):
        number = int(char)
        total += number if index % 2 else number * 3
    check = (10 - (total % 10)) % 10
    return f"{body}{check}"


def write_status(path: Path, text: str) -> None:
    path.write_text(text + "\n", encoding="utf-8")


def main() -> int:
    parser = argparse.ArgumentParser(description="Скачать артикулы для DocFiller")
    parser.add_argument("--config", default=str(ROOT / "config.ini"))
    parser.add_argument("--credentials")
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()

    cfg = load_config(Path(args.config))
    cache_path = ROOT / cfg.get("script", "cache", fallback="articles_cache.txt")
    status_path = ROOT / cfg.get("script", "status", fallback="fetch_status.txt")

    try:
        creds_path = resolve_credentials(cfg, args.credentials)
        spreadsheet_id = cfg.get("google", "spreadsheet_id")
        sheet = cfg.get("google", "sheet", fallback="Sheet1")
        column = column_letter(cfg.get("google", "column", fallback="A"))
        pad_width = cfg.getint("barcode", "pad_width", fallback=5)
        skip_duplicates = cfg.getboolean("script", "skip_duplicates", fallback=True)
        prefix = cfg.get("barcode", "prefix", fallback="20")
        suffix = cfg.get("barcode", "suffix", fallback="00010")

        raw = fetch_column(spreadsheet_id, sheet, column, creds_path)
        articles, skipped = normalize_articles(raw, pad_width, skip_duplicates)
        if not articles:
            raise RuntimeError("в таблице нет ни одного числового артикула")

        barcodes = [ean13(article, prefix, suffix) for article in articles]
        if args.dry_run:
            print(f"raw={len(raw)} articles={len(articles)} skipped={len(skipped)}")
            print("first", articles[0], barcodes[0])
            print("last", articles[-1], barcodes[-1])
            return 0

        cache_path.write_text("\n".join(articles) + "\n", encoding="utf-8")
        write_status(status_path, f"OK {len(articles)}")
        print(f"OK {len(articles)}")
        if skipped:
            print(f"skipped {len(skipped)}", file=sys.stderr)
        return 0
    except Exception as exc:
        write_status(status_path, f"ERR {exc}")
        print(f"ERR {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
