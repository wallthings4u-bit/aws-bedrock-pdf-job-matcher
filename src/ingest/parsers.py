import base64
import email
from email import policy
import hashlib
import hmac
import json
import re
import urllib.request


def parse_raw_email(raw_bytes: bytes) -> dict:
    """
    Amazon SESがS3に保存した生メールデータ（EML形式のバイト列）を解析し、
    送信元・件名・日時・本文テキスト・含まれるドメイン一覧を抽出する。
    """
    # Python標準のemailライブラリでバイト列をメールオブジェクトにパース（文字コード自動デコード）
    msg = email.message_from_bytes(raw_bytes, policy=policy.default)

    sender = msg.get("From", "")
    subject = msg.get("Subject", "(件名なし)")
    date_str = msg.get("Date", "")

    # メール本文（プレーンテキスト部分）の抽出処理
    body = ""
    if msg.is_multipart():
        # HTMLメールや添付ファイルが混在するマルチパート形式の場合、テキスト本文だけを探す
        for part in msg.walk():
            content_type = part.get_content_type()
            disposition = str(part.get("Content-Disposition", ""))
            if content_type == "text/plain" and "attachment" not in disposition:
                body = part.get_content()
                break
    else:
        # シンプルなテキストメールの場合はそのまま本文を取得
        body = msg.get_content()

    # 【重要】ドメイン抽出ロジック
    # 普段のGmailから自動転送した場合、メールヘッダの「From」は自分のGmailアドレスになる。
    # そのため、元のエージェントのドメイン（@persol.co.jp等）が本文冒頭の転送履歴（From: 〜）に
    # 書かれているケースを考慮し、「Fromヘッダ ＋ 本文の先頭1500文字」から全ドメインを抜き出す。
    search_target = f"{sender}\n{body[:1500]}"
    found_domains = set(re.findall(r"@([a-zA-Z0-9.-]+\.[a-zA-Z]{2,})", search_target))

    return {
        "channel": "Email",
        "source_name": sender,
        "domains": [d.lower() for d in found_domains], # 小文字に統一して比較しやすくする
        "subject": subject,
        "date": date_str,
        "body": body.strip(),
    }


def verify_line_signature(body_str: str, signature: str, channel_secret: str) -> bool:
    """
    LINE Messaging APIから送られてきたWebhookリクエストが本物かどうかを検証する。
    （Lambda Function URLを公開しているため、なりすましアクセスを弾くための必須セキュリティ処理）
    """
    if not signature or not channel_secret:
        return False

    # チャネルシークレットを鍵にしてリクエストボディのHMAC-SHA256ハッシュを計算
    hash_digest = hmac.new(
        channel_secret.encode("utf-8"),
        body_str.encode("utf-8"),
        hashlib.sha256,
    ).digest()
    expected_sig = base64.b64encode(hash_digest).decode("utf-8")

    # タイミング攻撃を防ぐ安全な文字列比較関数で一致確認
    return hmac.compare_digest(expected_sig, signature)


def get_line_sender_name(source: dict, access_token: str) -> str:
    """
    LINEのWebhookイベントに含まれるユーザーIDまたはグループIDを使って、
    LINE公式APIから「表示名（Display Name）」または「グループ名」を取得する。
    """
    source_type = source.get("type")
    url = None

    # 1対1トークならプロフィールAPI、グループトークならグループ概要APIのURLを組み立てる
    if source_type == "user" and source.get("userId"):
        url = f"https://line.me{source['userId']}"
    elif source_type == "group" and source.get("groupId"):
        url = f"https://line.me{source['groupId']}/summary"

    if not url or not access_token:
        return "Unknown LINE User"

    # 外部ライブラリ（requests等）を増やさないよう、Python標準のurllibでAPIを呼び出す
    req = urllib.request.Request(
        url,
        headers={"Authorization": f"Bearer {access_token}"},
    )
    try:
        with urllib.request.urlopen(req, timeout=5) as res:
            data = json.loads(res.read().decode("utf-8"))
            return data.get("displayName") or data.get("groupName") or "Unknown"
    except Exception as e:
        print(f"Failed to fetch LINE profile: {e}")
        return "Unknown"
