#Bedrock推論・PDF読込専用
import json
import os
import re

import boto3

from prompts import SYSTEM_PROMPT, USER_PROMPT

s3 = boto3.client("s3")
bedrock = boto3.client("bedrock-runtime")

ARCHIVE_BUCKET = os.environ["ARCHIVE_BUCKET_NAME"]
MODEL_ID = os.environ.get("BEDROCK_MODEL_ID", "amazon.nova-lite-v1:0")


def _sanitize_doc_name(s3_key: str) -> str:
    """Bedrock APIの制約（英数字・ハイフン・空白のみ）に合わせてファイル名を整形"""
    base = os.path.basename(s3_key).rsplit(".", 1)[0]
    sanitized = re.sub(r"[^a-zA-Z0-9\-]", "-", base)
    return sanitized[:50] or "document"


def _load_knowledge_pdfs() -> list[dict]:
    """Archiveバケットの knowledge/ 配下にある職務経歴書・希望条件PDF群を取得する"""
    response = s3.list_objects_v2(Bucket=ARCHIVE_BUCKET, Prefix="knowledge/")
    doc_blocks = []

    for item in response.get("Contents", []):
        key = item["Key"]
        if not key.lower().endswith(".pdf"):
            continue

        pdf_bytes = s3.get_object(Bucket=ARCHIVE_BUCKET, Key=key)["Body"].read()
        doc_blocks.append(
            {
                "document": {
                    "format": "pdf",
                    "name": f"knowledge-{_sanitize_doc_name(key)}",
                    "source": {"bytes": pdf_bytes},
                }
            }
        )
        # Bedrockの1リクエストあたりドキュメント添付上限（最大5ファイル）に配慮
        if len(doc_blocks) >= 4:
            break

    return doc_blocks


def evaluate_job_pdf(job_pdf_key: str) -> dict:
    """ナレッジPDF群と新着案件PDFをBedrock (Nova Lite) に送信し、評価結果の辞書を返す"""
    knowledge_blocks = _load_knowledge_pdfs()

    job_pdf_bytes = s3.get_object(Bucket=ARCHIVE_BUCKET, Key=job_pdf_key)["Body"].read()
    job_block = {
        "document": {
            "format": "pdf",
            "name": f"target-job-{_sanitize_doc_name(job_pdf_key)}",
            "source": {"bytes": job_pdf_bytes},
        }
    }

    user_content = knowledge_blocks + [job_block, {"text": USER_PROMPT}]

    response = bedrock.converse(
        modelId=MODEL_ID,
        system=[{"text": SYSTEM_PROMPT}],
        messages=[{"role": "user", "content": user_content}],
        inferenceConfig={"temperature": 0.2, "maxTokens": 2048},
    )

    raw_text = response["output"]["message"]["content"][0]["text"].strip()
    cleaned_json = re.sub(r"^```(?:json)?\s*|\s*```$", "", raw_text, flags=re.MULTILINE).strip()
    return json.loads(cleaned_json)
