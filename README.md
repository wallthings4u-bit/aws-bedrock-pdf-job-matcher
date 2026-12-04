# aws-bedrock-pdf-job-matcher

Amazon Bedrock (Nova Lite) と完全サーバーレス構成を活用した、**マルチチャネル（メール・LINE）案件情報の自動収集・PDF統合ナレッジ照合・返信ドラフト自動生成システム**です。

## 1. 開発背景・解決する課題
複数の派遣会社・フリーランスエージェントからメールやLINE経由でバラバラに届く案件情報を1箇所のS3データレイクに自動集約し、以下のプロセスを完全自動化します。

1. **マルチチャネル正規化（PDF統合）**：メール（Amazon SES）とLINE（Messaging API Webhook）から届く非正規テキストをホワイトリスト判定し、共通レイアウトのA4 PDFへ自動変換してS3へ保存。
2. **PDFネイティブAI照合（Bedrock Nova Lite）**：S3に事前配置した**自身の職務経歴書PDF・希望条件PDF**と新着案件PDFをBedrockのマルチモーダル入力（Converse API）へ直接渡し、適合度スコアとマッチ理由を分析。
3. **返信ドラフト自動生成＆即時メール通知**：
   - **本命候補（80点以上）**：経歴（AWS 3冠・Python実務等）の強みを活かしたエントリー返信文を生成して即時メール通知。
   - **条件外（見送り）**：丁寧なお断りに加え、保有資格・技術スタック・GitHubポートフォリオをアピールして別案件を引き出す返信文を生成。

*(※PDFをそのままS3＋Bedrockで処理する汎用基盤のため、将来的な確定申告・年末調整の領収書PDF解析パイプラインにも流用可能な設計です)*

---

## 2. システムアーキテクチャ

```text
[入力チャネル]
  ├── ① エージェントメール (Gmail自動転送) ──▶ [Amazon SES] ──▶ [S3: Raw Bucket]
  └── ② LINE公式アカウント (転送・グループ) ──▶ [Lambda Function URL]
                                                        │
                                                        ▼ (S3 Event / Webhook)
                                             [Lambda 1: Ingest & Normalize]
                                              ・署名検証 / ホワイトリスト判定
                                              ・日本語PDF生成 (ReportLab)
                                                        │
                                                        ▼
[S3: Knowledge (手動配置)]                   [S3: Archive Bucket (jobs/*.pdf)]
  ・職務経歴書.pdf                                       │
  ・希望条件.pdf                                         ▼ (S3 ObjectCreated)
  ・filters.json                             [Lambda 2: Evaluator & Drafter]
         │                                              │
         └──────────────▶ [Amazon Bedrock (Nova Lite)] ◀┘
                           ・PDF直接読込による照合・スコア算出
                           ・エントリー / お断り＋PR返信案生成
                                        │
                        ┌───────────────┴───────────────┐
                        ▼                               ▼
               [Amazon DynamoDB]                  [Amazon SNS]
               ・判定結果/単価/返信案             ・自分のメールへ即時通知
                 の台帳保存 (オンデマンド)
```

---

## 3. コスト最適化の工夫（概算：月額 約20〜50円）
常時稼働リソース（OpenSearch Serverless, RDS, ECS等）を一切排除し、イベント駆動＋従量課金のみで構築しています。

- **Amazon Bedrock (`amazon.nova-lite-v1:0`)**：超低単価かつPDF直接入力に対応しているため、別途OCRサービスやベクトルDB不要で高精度なドキュメント照合を実現。
- **Lambda Function URL**：LINE Webhookの受け口にAPI Gatewayを使わずFunction URL（無料）を採用し、コード内で `X-Line-Signature`（HMAC-SHA256）を検証。
- **Amazon DynamoDB**：`PAY_PER_REQUEST`（オンデマンド課金）を採用し、アイドルコストをゼロに抑制。
- **Amazon S3 ライフサイクル**：生メール原本（Rawバケット）は90日後に `GLACIER_IR` へ自動移行。

---

## 4. ディレクトリ構成

```text
aws-bedrock-pdf-job-matcher/
├── .github/workflows/
│   └── deploy.yml              # OIDC認証 / tfsec静的解析 / 自動ビルド＆Terraform Apply
├── docs/
│   └── filters.example.json    # S3配置用ホワイトリスト設定のサンプル雛形
├── src/
│   ├── ingest/                 # Lambda 1: メール・LINE取り込み＆統一PDF生成
│   │   ├── handler.py
│   │   ├── parsers.py
│   │   ├── pdf_generator.py
│   │   └── requirements.txt
│   └── evaluator/              # Lambda 2: Bedrock PDF照合・DynamoDB保存・SNS通知
│       ├── handler.py
│       ├── bedrock_client.py
│       ├── storage_notifier.py
│       └── prompts.py
└── terraform/                  # 用途・責務ごとに分割したIaC定義（全10ファイル）
    ├── providers.tf
    ├── variables.tf
    ├── s3.tf
    ├── dynamodb.tf
    ├── ses_sns.tf
    ├── iam_ingest.tf
    ├── iam_evaluator.tf
    ├── lambda_ingest.tf
    ├── lambda_evaluator.tf
    └── outputs.tf
```

---

## 5. デプロイ・初期セットアップ手順

### Step 1: GitHub Secrets の登録
リポジトリの `Settings > Secrets and variables > Actions` に以下を登録します。

| Secret名 | 内容 |
| :--- | :--- |
| `AWS_ROLE_ARN` | GitHub Actions OIDC認証用IAMロールのARN |
| `TF_STATE_BUCKET` | `terraform.tfstate` 保存用の既存S3バケット名 |
| `SES_RECEIVE_DOMAIN` | メール受信用サブドメイン（例: `://example.com`） |
| `NOTIFICATION_EMAIL` | AI判定結果を受け取るメールアドレス |
| `LINE_CHANNEL_SECRET` | LINE Messaging API チャネルシークレット |
| `LINE_CHANNEL_ACCESS_TOKEN` | LINE Messaging API チャネルアクセストークン |

### Step 2: `main` ブランチへプッシュ（自動デプロイ）
`main` ブランチへプッシュすると GitHub Actions が起動し、`tfsec` 検査後にインフラとLambdaが自動構築されます。

### Step 3: デプロイ後の開通設定（初回のみ）
1. **SNSメール承認**：`NOTIFICATION_EMAIL` 宛に届く確認メールの「Confirm subscription」をクリック。
2. **SES DNS設定**：`terraform output` で出力された検証トークンをDNSの `TXT` レコード（`_amazonses.<サブドメイン>`）へ登録し、`MX` レコード（`10 ://amazonaws.com`）を追加。
3. **LINE Webhook登録**：出力された `line_webhook_url` を LINE Developers コンソールの Webhook URL に登録し、「Webhookの利用」をオンにする。
4. **ナレッジPDF＆フィルタ設定のアップロード**：Archive用S3バケットの `knowledge/` フォルダ配下に以下をアップロードする。
   - `knowledge/resume.pdf`（職務経歴書PDF）
   - `knowledge/preferences.pdf`（希望条件PDF）
   - `knowledge/filters.json`（`docs/filters.example.json` を元に実際のドメイン・LINE名を記載したもの）
