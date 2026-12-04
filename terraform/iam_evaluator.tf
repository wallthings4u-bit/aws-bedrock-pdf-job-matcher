# ==============================================================================
# Lambda 2（Evaluator: Bedrock AI分析・DynamoDB保存・SNS通知）用のIAMロール＆ポリシー
# ==============================================================================

# Lambdaサービスがこのロールを引き受ける（AssumeRole）ための信頼ポリシー
resource "aws_iam_role" "evaluator_role" {
  name = "${var.project_name}-evaluator-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
    }]
  })
}

# Lambda 2に許可する最小権限の定義
resource "aws_iam_role_policy" "evaluator_policy" {
  name = "${var.project_name}-evaluator-policy"
  role = aws_iam_role.evaluator_role.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      # 【ログ出力】Bedrockの推論結果やエラー調査用にCloudWatch Logsへの書き込みを許可
      {
        Sid      = "AllowCloudWatchLogs"
        Effect   = "Allow"
        Action   = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "arn:aws:logs:${var.aws_region}:${data.aws_caller_identity.current.account_id}:*"
      },
      # 【PDF読込・一覧取得】knowledge/内の職務経歴書PDF一覧の取得(ListBucket)と、各PDF本体(GetObject)の読込を許可
      {
        Sid    = "AllowReadArchivePdfAndKnowledge"
        Effect = "Allow"
        Action = ["s3:GetObject", "s3:ListBucket"]
        Resource = [
          aws_s3_bucket.archive.arn,
          "${aws_s3_bucket.archive.arn}/*"
        ]
      },
      # 【判定結果の台帳保存】AIによる案件評価スコア・要約・返信ドラフトをDynamoDBへ記録・更新する権限を許可
      {
        Sid      = "AllowDynamoDBWrite"
        Effect   = "Allow"
        Action   = ["dynamodb:PutItem", "dynamodb:GetItem", "dynamodb:UpdateItem"]
        Resource = aws_dynamodb_table.jobs.arn
      },
      # 【生成AI推論の実行】Amazon BedrockのNova Liteモデル限定でPDF分析・返信文生成APIの呼び出しを許可
      {
        Sid      = "AllowBedrockNovaLite"
        Effect   = "Allow"
        Action   = ["bedrock:InvokeModel"]
        Resource = "arn:aws:bedrock:${var.aws_region}::foundation-model/amazon.nova-lite-v1:0"
      },
      # 【メール通知の配信】AI判定結果と返信ドラフトを自分のメールアドレス宛てSNSトピックへ送信する権限を許可
      {
        Sid      = "AllowSnsPublish"
        Effect   = "Allow"
        Action   = ["sns:Publish"]
        Resource = aws_sns_topic.job_alerts.arn
      },
      # 【エラー退避（DLQ）】Bedrockスロットリング等で非同期実行がリトライ後も失敗した際、イベントデータをSQSへ退避する権限を許可
      {
        Sid      = "AllowSendToDeadLetterQueue"
        Effect   = "Allow"
        Action   = ["sqs:SendMessage"]
        Resource = aws_sqs_queue.evaluator_dlq.arn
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
