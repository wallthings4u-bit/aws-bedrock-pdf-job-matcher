from datetime import datetime
import json
import os
import urllib.parse
import uuid

import boto3

from parsers import get_line_sender_name, parse_raw_email, verify_line_signature
from pdf_generator import build_job_pdf

s3 = boto3.client("s3")

RAW_BUCKET = os.environ["RAW_BUCKET_NAME"]
ARCHIVE_BUCKET = os.environ["ARCHIVE_BUCKET_NAME"]
LINE_CHANNEL_SECRET = os.environ.get("LINE_CHANNEL_SECRET", "")
LINE_CHANNEL_ACCESS_TOKEN = os.environ.get("LINE_CHANNEL_ACCESS_TOKEN", "")
ALLOWED_EMAIL_DOMAINS = [
    d.strip().lower().lstrip("@")
    for d in os.environ.get("ALLOWED_EMAIL_DOMAINS", "").split(",")
    if d.strip()
]


def _is_allowed_email(domains: list[str]) -> bool:
    """抽出されたドメイン一覧に許可ドメイン（サブドメイン含む）が含まれるか判定する"""
    if not ALLOWED_EMAIL_DOMAINS:
        return True
    for found in domains:
        for allowed in ALLOWED_EMAIL_DOMAINS:
            if found == allowed or found.endswith(f".{allowed}"):
                return True
    return False


def _save_job_pdf(job_data: dict, prefix_tag: str) -> str:
    """正規化データをPDF化し、Archiveバケットの jobs/ 配下に保存する"""
    pdf_bytes = build_job_pdf(job_data)
    timestamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    unique_id = uuid.uuid4().hex[:8]
    s3_key = f"jobs/{timestamp}_{prefix_tag}_{unique_id}.pdf"

    s3.put_object(
        Bucket=ARCHIVE_BUCKET,
        Key=s3_key,
        Body=pdf_bytes,
        ContentType="application/pdf",
    )
    print(f"Saved job PDF to s3://{ARCHIVE_BUCKET}/{s3_key}")
    return s3_key


def _handle_s3_email_event(event: dict) -> dict:
    """SESがRawバケット(email/)に保存したメールを処理する"""
    for record in event.get("Records", []):
        bucket = record["s3"]["bucket"]["name"]
        key = urllib.parse.unquote_plus(record["s3"]["object"]["key"])

        if bucket != RAW_BUCKET or not key.startswith("email/"):
            continue

        print(f"Processing raw email: s3://{bucket}/{key}")
        obj = s3.get_object(Bucket=bucket, Key=key)
        raw_bytes = obj["Body"].read()

        parsed = parse_raw_email(raw_bytes)
        found_domains = parsed.get("domains", [])

        if not _is_allowed_email(found_domains):
            print(f"Skipped email (unmatched domains: {found_domains}): {key}")
            continue

        job_data = {
            "subject": parsed.get("subject", "(件名なし)"),
            "channel": parsed.get("channel", "Email"),
            "source_name": parsed.get("source_name", "Unknown Sender"),
            "body": parsed.get("body", ""),
        }
        _save_job_pdf(job_data, "email")

    return {"statusCode": 200, "body": "Email processed"}


def _handle_line_webhook(event: dict) -> dict:
    """Lambda Function URL経由のLINE Messaging API Webhookを処理する"""
    headers = {k.lower(): v for k, v in (event.get("headers") or {}).items()}
    signature = headers.get("x-line-signature", "")
    body_str = event.get("body") or ""

    if LINE_CHANNEL_SECRET and not verify_line_signature(
        body_str, signature, LINE_CHANNEL_SECRET
    ):
        print("Invalid LINE signature")
        return {"statusCode": 401, "body": "Invalid signature"}

    payload = json.loads(body_str) if body_str else {}
    events = payload.get("events", [])

    # LINE Developersの「検証(Verify)」ボタン押下時は events が空配列で届く
    if not events:
        print("LINE Webhook verification request succeeded")
        return {
            "statusCode": 200,
            "headers": {"Content-Type": "application/json"},
            "body": json.dumps({"status": "ok"}),
        }

    for line_event in events:
        if line_event.get("type") != "message":
            continue
        message = line_event.get("message", {})
        if message.get("type") != "text":
            continue

        text = message.get("text", "")
        source = line_event.get("source", {})
        sender_name = get_line_sender_name(source, LINE_CHANNEL_ACCESS_TOKEN)
        first_line = text.splitlines()[0][:40] if text.strip() else "LINE案件メッセージ"

        job_data = {
            "subject": first_line,
            "channel": "LINE",
            "source_name": sender_name,
            "body": text,
        }
        _save_job_pdf(job_data, "line")

    return {
        "statusCode": 200,
        "headers": {"Content-Type": "application/json"},
        "body": json.dumps({"status": "ok"}),
    }


def lambda_handler(event: dict, context) -> dict:
    """S3イベントとLINE Webhook（Function URL）の振り分けエントリポイント"""
    if "Records" in event:
        return _handle_s3_email_event(event)
    return _handle_line_webhook(event)
