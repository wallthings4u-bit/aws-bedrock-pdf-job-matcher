from datetime import datetime
import io
import os
from xml.sax.saxutils import escape

from reportlab.lib.pagesizes import A4
from reportlab.lib.styles import ParagraphStyle, getSampleStyleSheet
from reportlab.lib.units import mm
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.platypus import Paragraph, SimpleDocTemplate, Spacer


def _register_japanese_font() -> str:
    """
    Lambdaパッケージ内に同梱された日本語フォント（fonts/ipag.ttf）をReportLabに登録する。
    フォントが見つからない環境（ローカル簡易テスト時など）では標準のHelveticaにフォールバックする。
    """
    font_path = os.path.join(os.path.dirname(__file__), "fonts", "ipag.ttf")
    if os.path.exists(font_path):
        pdfmetrics.registerFont(TTFont("IPAGothic", font_path))
        return "IPAGothic"
    return "Helvetica"


def build_job_pdf(job_data: dict) -> bytes:
    """
    メール・LINEから抽出した正規化辞書データを受け取り、
    A4サイズの統一レイアウトPDFを生成してバイト列（bytes）として返す。
    """
    font_name = _register_japanese_font()

    # ディスク（/tmp）を使わずメモリ上で直接PDFバイナリを組み立てる
    buffer = io.BytesIO()

    # A4用紙・上下左右15mm余白のドキュメント枠を作成
    doc = SimpleDocTemplate(
        buffer,
        pagesize=A4,
        rightMargin=15 * mm,
        leftMargin=15 * mm,
        topMargin=15 * mm,
        bottomMargin=15 * mm,
    )

    # タイトル・メタ情報・本文それぞれの文字サイズや行間スタイルを定義
    styles = getSampleStyleSheet()
    title_style = ParagraphStyle(
        "JobTitle",
        parent=styles["Heading1"],
        fontName=font_name,
        fontSize=13,
        leading=18,
        spaceAfter=8,
    )
    meta_style = ParagraphStyle(
        "JobMeta",
        parent=styles["Normal"],
        fontName=font_name,
        fontSize=9,
        leading=13,
        spaceAfter=10,
    )
    body_style = ParagraphStyle(
        "JobBody",
        parent=styles["Normal"],
        fontName=font_name,
        fontSize=10,
        leading=15,
    )

    received_at = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    subject = escape(job_data.get("subject", "(件名なし)"))
    channel = escape(job_data.get("channel", "Unknown"))
    source_name = escape(job_data.get("source_name", "Unknown"))

    # ReportLabのParagraphは内部でXMLタグを解釈するため、
    # 本文中の「<」「>」「&」をエスケープした上で、改行コード(\n)を<br/>タグに変換する
    raw_body = job_data.get("body", "")
    formatted_body = escape(raw_body).replace("\n", "<br/>")

    # PDFに上から順番に配置するパーツリストを組み立て
    elements = [
        Paragraph(f"【案件情報】{subject}", title_style),
        Paragraph(
            f"<b>取込チャネル:</b> {channel} ／ "
            f"<b>送信元:</b> {source_name} ／ "
            f"<b>取込日時:</b> {received_at}",
            meta_style,
        ),
        Spacer(1, 4 * mm), # ヘッダと本文の間に4mmの余白を挿入
        Paragraph(formatted_body, body_style),
    ]

    # PDFのレンダリング実行
    doc.build(elements)
    return buffer.getvalue()
