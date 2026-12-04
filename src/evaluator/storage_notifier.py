#DynamoDB保存・SNS通知専用
from datetime import datetime
import os

import boto3

dynamodb = boto3.resource("dynamodb")
sns = boto3.client("sns")

ARCHIVE_BUCKET = os.environ["ARCHIVE_BUCKET_NAME"]
TABLE_NAME = os.environ["TABLE_NAME"]
SNS_TOPIC_ARN = os.environ["SNS_TOPIC_ARN"]


def save_to_dynamodb(job_id: str, s3_key: str, evaluation: dict) -> None:
    """AIの判定結果・案件メタデータ・返信ドラフトをDynamoDBへ保存する"""
    table = dynamodb.Table(TABLE_NAME)
    table.put_item(
        Item={
            "job_id": job_id,
            "evaluated_at": datetime.now().isoformat(),
            "s3_pdf_path": f"s3://{ARCHIVE_BUCKET}/{s3_key}",
            "is_match": bool(evaluation.get("is_match", False)),
            "score": int(evaluation.get("score", 0)),
            "job_title": evaluation.get("job_title", "不明"),
            "unit_price": evaluation.get("unit_price", "記載なし"),
            "work_style": evaluation.get("work_style", "不明"),
            "summary": evaluation.get("summary", ""),
            "match_reason": evaluation.get("match_reason", ""),
            "reply_draft": evaluation.get("reply_draft", ""),
        }
    )


def send_sns_notification(s3_key: str, evaluation: dict) -> None:
    """AIの判定結果とコピペ用返信ドラフトをAmazon SNS経由でメール通知する"""
    is_match = evaluation.get("is_match", False)
    score = evaluation.get("score", 0)
    title = evaluation.get("job_title", "案件情報")
    badge = "★本命候補" if is_match else "見送り(お断り案あり)"

    subject = f"【{badge} / {score}点】{title}"[:100]

    message = f"""新しい案件のAI自動判定が完了しました。

========================================
■ 判定結果: {badge}（適合度スコア: {score} / 100点）
■ 案件名  : {title}
■ 単価    : {evaluation.get('unit_price', '記載なし')}
■ 勤務形態: {evaluation.get('work_style', '不明')}
■ 保存PDF : s3://{ARCHIVE_BUCKET}/{s3_key}
========================================

【1. 案件要約】
{evaluation.get('summary', '')}

【2. 職務経歴書との照合・評価理由】
{evaluation.get('match_reason', '')}

【3. そのまま使える返信ドラフト】
----------------------------------------
{evaluation.get('reply_draft', '')}
----------------------------------------
"""

    sns.publish(TopicArn=SNS_TOPIC_ARN, Subject=subject, Message=message)
