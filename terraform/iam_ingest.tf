# ==============================================================================
# Lambda 1（Ingest: メール/LINE取り込み・PDF化）用のIAMロール＆ポリシー
# ==============================================================================

# Lambdaサービスがこのロールを引き受ける（AssumeRole）ための信頼ポリシー
resource "aws_iam_role" "ingest_role" {
  name = "${var.project_name}-ingest-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
    }]
  })
}

# Lambda 1に許可する最小権限の定義
resource "aws_iam_role_policy" "ingest_policy" {
  name = "${var.project_name}-ingest-policy"
  role = aws_iam_role.ingest_role.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      # 【ログ出力】Lambdaの実行履歴やエラー調査用にCloudWatch Logsへの書き込みを許可
      {
        Sid      = "AllowCloudWatchLogs"
        Effect   = "Allow"
        Action   = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "arn:aws:logs:${var.aws_region}:${data.aws_caller_identity.current.account_id}:*"
      },
      # 【原本データの取得・保管】SESが保存した生メールの読込(GetObject)と、LINE生ログの保存(PutObject)を許可
      {
        Sid      = "AllowRawS3Access"
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject"]
        Resource = "${aws_s3_bucket.raw.arn}/*"
      },
      # 【フィルタ設定の読込】ホワイトリスト(knowledge/filters.json)の読み取りのみ許可（誤削除防止のためGetに限定）
      {
        Sid      = "AllowReadFiltersFromArchive"
        Effect   = "Allow"
        Action   = ["s3:GetObject"]
        Resource = "${aws_s3_bucket.archive.arn}/knowledge/*"
      },
      # 【統一PDFの保存】正規化した案件PDFをArchiveバケットの jobs/ フォルダへ書き込む権限のみ許可
      {
        Sid      = "AllowWriteJobPdfToArchive"
        Effect   = "Allow"
        Action   = ["s3:PutObject"]
        Resource = "${aws_s3_bucket.archive.arn}/jobs/*"
      },
      # 【分散トレーシング】AWS X-Rayへトレースデータおよびテレメトリレコードを送信する権限を許可
      {
        Sid      = "AllowXRayTracing"
        Effect   = "Allow"
        Action   = ["xray:PutTraceSegments", "xray:PutTelemetryRecords"]
        Resource = "*"
      }
    ]
  })
}
