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
  role             = aws_iam_role.ingest_role.arn
  handler          = "handler.lambda_handler"
  runtime          = "python3.12"
  timeout          = 30
  memory_size      = 512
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
      ALLOWED_EMAIL_DOMAINS     = join(",", var.allowed_email_domains)
    }
  }
}

# LINE Messaging APIのWebhookを受け取る専用HTTPSエンドポイント（API Gateway不要で無料）
resource "aws_lambda_function_url" "line_webhook" {
  function_name      = aws_lambda_function.ingest.function_name
  authorization_type = "NONE"
}

# LINEからのWebhookリクエスト（Function URL）をパブリック許可する権限①（InvokeFunctionUrl）
#tfsec:ignore:aws-lambda-restrict-source-arn
resource "aws_lambda_permission" "allow_line_webhook_url" {
  statement_id           = "AllowPublicFunctionUrlInvoke"
  action                 = "lambda:InvokeFunctionUrl"
  function_name          = aws_lambda_function.ingest.function_name
  principal              = "*"
  function_url_auth_type = "NONE"
}

# LINEからのWebhookリクエスト（Function URL）をパブリック許可する権限②（InvokeFunction）
#tfsec:ignore:aws-lambda-restrict-source-arn
resource "aws_lambda_permission" "allow_line_webhook_invoke" {
  statement_id  = "AllowPublicFunctionInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.ingest.function_name
  principal     = "*"
}

# Raw用S3バケットからLambda 1を呼び出すための実行許可設定
resource "aws_lambda_permission" "allow_raw_s3" {
  statement_id  = "AllowExecutionFromRawS3"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.ingest.function_name
  principal     = "s3.amazonaws.com"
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

  depends_on = [aws_lambda_permission.allow_raw_s3]
}
