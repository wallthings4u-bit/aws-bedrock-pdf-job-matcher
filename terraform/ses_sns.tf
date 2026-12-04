# ==============================================================================
# 1. Amazon SNS（AI判定結果・返信ドラフトを自分のメールへ通知する仕組み）
# ==============================================================================

# SNSトピック（通知の配信チャンネル本体）の作成
#tfsec:ignore:aws-sns-topic-encryption-use-cmk
resource "aws_sns_topic" "job_alerts" {
  name = "${var.project_name}-alerts"

  # 【セキュリティ】配信メッセージの暗号化（AWS管理キーを使用）
  # tfsecなどの静的セキュリティ解析をパスするために設定します。
  kms_master_key_id = "alias/aws/sns"
}

# SNSサブスクリプション（トピックに届いた通知を「どこへ」「どうやって」送るかの紐付け）
# ※初回 terraform apply 後、指定したメールアドレス宛に「AWS Notification - Subscription Confirmation」
#   という確認メールが届くので、中のリンクを1回クリックすると通知が有効になります。
resource "aws_sns_topic_subscription" "email_target" {
  topic_arn = aws_sns_topic.job_alerts.arn
  protocol  = "email"                # 配信プロトコル（今回はメール送信）
  endpoint  = var.notification_email # 送信先の自分用メールアドレス（variables.tfから注入）
}


# ==============================================================================
# 2. Amazon SES（独自ドメイン宛ての転送メールを受信してS3へ保存する仕組み）
# ==============================================================================

# 受信に使用する独自ドメイン（サブドメイン）をSESに登録・所有権証明するためのリソース
# ※apply後に発行される検証トークンを、ドメイン管理画面（Route53やお名前.com等）のTXTレコードに登録します。
resource "aws_ses_domain_identity" "receive_domain" {
  domain = var.ses_receive_domain
}

# メール受信ルールセット（複数の受信ルールをまとめる親コンテナ）の作成
resource "aws_ses_receipt_rule_set" "main" {
  rule_set_name = "${var.project_name}-ruleset"
}

# 作成したルールセットを「現在有効（アクティブ）」な状態に切り替える設定
# ※SESはルールセットを作っただけでは動かず、このリソースで有効化する必要があります。
resource "aws_ses_active_receipt_rule_set" "main" {
  rule_set_name = aws_ses_receipt_rule_set.main.rule_set_name
}

# 実際のメール受信アクション定義（「指定ドメイン宛てにメールが来たらS3へ保存する」）
resource "aws_ses_receipt_rule" "store_to_s3" {
  name          = "store-incoming-job-emails"
  rule_set_name = aws_ses_receipt_rule_set.main.rule_set_name

  # このドメイン宛て（例: ingest@jobs.wallthings4u.online）のメールをすべて受け取る
  recipients   = [var.ses_receive_domain]
  enabled      = true # ルールを有効化
  scan_enabled = true # SES標準のスパム・ウイルススキャンを有効化

  # 受信したメールをそのまま生データ（EML形式）としてRaw用S3バケットへ保存するアクション
  s3_action {
    bucket_name       = aws_s3_bucket.raw.bucket
    object_key_prefix = "email/" # バケット内の "email/" フォルダ配下に保存
    position          = 1        # アクションの実行順番（1番目）
  }

  # S3バケット側に「SESからの書き込みを許可するポリシー」が設定された後にこのルールを作るよう順序を制御
  depends_on = [aws_s3_bucket_policy.ses_write_raw]
}
