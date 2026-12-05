import os
import urllib.parse

from bedrock_client import evaluate_job_pdf
from storage_notifier import save_to_dynamodb, send_sns_notification

ARCHIVE_BUCKET = os.environ["ARCHIVE_BUCKET_NAME"]


def lambda_handler(event: dict, context) -> dict:
    """Archiveバケット (jobs/*.pdf) 作成イベントを受けて分析・保存・通知を実行"""
    for record in event.get("Records", []):
        bucket = record["s3"]["bucket"]["name"]
        key = urllib.parse.unquote_plus(record["s3"]["object"]["key"])

        if bucket != ARCHIVE_BUCKET or not key.endswith(".pdf"):
            continue

        job_id = os.path.basename(key).replace(".pdf", "")
        print(f"Starting AI evaluation for: s3://{bucket}/{key}")

        # 1. Bedrockで職務経歴書PDFと新着案件PDFを照合分析
        evaluation = evaluate_job_pdf(key)

        # 2. 構造化結果をDynamoDBに保存
        save_to_dynamodb(job_id, key, evaluation)

        # 3. 判定結果と返信ドラフトをメール通知
        send_sns_notification(key, evaluation)

        print(f"Completed AI evaluation for {job_id}: score={evaluation.get('score')}")

    return {"statusCode": 200, "body": "Evaluation completed"}
