# ==============================================================================
# Lambda 2: AI Evaluator & Drafter（Bedrock PDF分析・DynamoDB保存・SNS通知）
# ==============================================================================

# src/evaluator ディレクトリを自動でZIPパッケージ化
data "archive_file" "evaluator_zip" {
  type        = "zip"
  source_dir  = "${path.module}/../src/evaluator"
  output_path = "${path.module}/.build/evaluator.zip"
}

# Lambda関数本体
resource "aws_lambda_function" "evaluator" {
  function_name    = "${var.project_name}-evaluator"
  role             = aws_iam_role.evaluator_role.arn # iam.tf で定義したロールを参照
  handler          = "handler.lambda_handler"
  runtime          = "python3.12"
  timeout          = 60 # BedrockのPDF複数枚読込・推論に備えて長めに設定
  memory_size      = 512
  filename         = data.archive_file.evaluator_zip.output_path
  source_code_hash = data.archive_file.evaluator_zip.output_base64sha256

  environment {
    variables = {
      ARCHIVE_BUCKET_NAME = aws_s3_bucket.archive.bucket
      TABLE_NAME          = aws_dynamodb_table.jobs.name
      SNS_TOPIC_ARN       = aws_sns_topic.job_alerts.arn
      BEDROCK_MODEL_ID    = "amazon.nova-lite-v1:0"
    }
  }
}

# Archive用S3バケットからLambda 2を呼び出すための実行許可設定
resource "aws_lambda_permission" "allow_archive_s3" {
  statement_id  = "AllowExecutionFromArchiveS3"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.evaluator.function_name
  principal     = "s3.amazonaws.com"
  source_arn    = aws_s3_bucket.archive.arn
}

# Archive用S3バケットの "jobs/*.pdf" に正規化PDFが保存されたら自動起動するトリガー
#S3バケット側に「ファイルが保存されたら、指定のLambdaに知らせる」
resource "aws_s3_bucket_notification" "archive_notifications" {
  bucket = aws_s3_bucket.archive.id

  lambda_function {
    lambda_function_arn = aws_lambda_function.evaluator.arn
    events              = ["s3:ObjectCreated:*"]
    filter_prefix       = "jobs/"
    filter_suffix       = ".pdf"
  }

  #先にLambda側の「許可証」ができてから、S3側の「通知設定」を作成
  depends_on = [aws_lambda_permission.allow_archive_s3]
}
