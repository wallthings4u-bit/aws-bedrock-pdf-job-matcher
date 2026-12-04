# ==============================================================================
# Lambda 1: Ingest & Normalize（メール/LINE取り込み・フィルタリング・統一PDF化）
# ==============================================================================

# src/ingest ディレクトリを自動でZIPパッケージ化
data "archive_file" "ingest_zip" {
  type        = "zip"
  source_dir  = "${path.module}/../src/ingest"
  output_path = "${path.module}/.build/ingest.zip"
}

# Lambda関数本体
resource "aws_lambda_function" "ingest" {
  function_name    = "${var.project_name}-ingest"
  role             = aws_iam_role.ingest_role.arn # iam.tf で定義したロールを参照
  handler          = "handler.lambda_handler"
  runtime          = "python3.12"
  timeout          = 30
  memory_size      = 512 # PDF生成（ReportLab）のため少し余裕を持たせたメモリ設定
  filename         = data.archive_file.ingest_zip.output_path
  source_code_hash = data.archive_file.ingest_zip.output_base64sha256

  # 【分散トレーシング】メール/LINE取り込み〜PDF変換処理のボトルネック可視化用（tfsec対策）
  tracing_config {
    mode = "Active"
  }

  environment {
    variables = {
      RAW_BUCKET_NAME           = aws_s3_bucket.raw.bucket
      ARCHIVE_BUCKET_NAME       = aws_s3_bucket.archive.bucket
      LINE_CHANNEL_SECRET       = var.line_channel_secret
      LINE_CHANNEL_ACCESS_TOKEN = var.line_channel_access_token
    }
  }
}

# LINE Messaging APIのWebhookを受け取る専用HTTPSエンドポイント（API Gateway不要で無料）
# ※セキュリティは handler.py 内の X-Line-Signature（HMAC-SHA256）検証で担保
resource "aws_lambda_function_url" "line_webhook" {
  function_name      = aws_lambda_function.ingest.function_name
  authorization_type = "NONE"
}

# LINEからのWebhookリクエスト（Function URL）をパブリック許可する権限
#tfsec:ignore:aws-lambda-restrict-source-arn
resource "aws_lambda_permission" "allow_line_webhook_url" {
  statement_id           = "AllowPublicFunctionUrlInvoke"
  action                 = "lambda:InvokeFunctionUrl"
  function_name          = aws_lambda_function.ingest.function_name
  principal              = "*"
  function_url_auth_type = "NONE"
}

# Raw用S3バケットからLambda 1を呼び出すための実行許可設定
resource "aws_lambda_permission" "allow_raw_s3" {
  statement_id  = "AllowExecutionFromRawS3"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.ingest.function_name
  principal     = "://amazonaws.com"
  source_arn    = aws_s3_bucket.raw.arn
}

# Raw用S3バケットの "email/" フォルダに新着ファイルが置かれたら自動起動するトリガー
resource "aws_s3_bucket_notification" "raw_notifications" {
  bucket = aws_s3_bucket.raw.id

  lambda_function {
    lambda_function_arn = aws_lambda_function.ingest.arn
    events              = ["s3:ObjectCreated:*"]
    filter_prefix       = "email/"
  }

  #先にLambda側の「許可証」ができてから、S3側の「通知設定」を作成
  depends_on = [aws_lambda_permission.allow_raw_s3]
}
