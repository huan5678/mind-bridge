#!/usr/bin/env python3
"""Generate test .xmind samples (modern JSON + legacy XML), deflated ZIPs
so the Swift inflate path is exercised. Run: python3 tools/make_samples.py"""
import json
import zipfile
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "Samples"
OUT.mkdir(exist_ok=True)

PNG_1PX = bytes.fromhex(
    "89504e470d0a1a0a0000000d49484452000000010000000108060000001f15c489"
    "0000000a49444154789c6360000000020001e221bc330000000049454e44ae426082"
)

modern_content = [
    {
        "id": "sheet1",
        "class": "sheet",
        "title": "總覽",
        "theme": {"id": "theme-rainbow", "map": {"properties": {"svg:fill": "#ffffff"}}},
        "rootTopic": {
            "id": "root1",
            "class": "topic",
            "title": "產品規劃",
            "structureClass": "org.xmind.ui.map.clockwise",
            "style": {"id": "style-root", "properties": {
                "svg:fill": "#0a84ff", "fo:color": "#ffffff",
                "fo:font-size": "18pt", "fo:font-weight": "bold",
                "shape-class": "org.xmind.topicShape.roundedRect"}},
            "children": {
                "attached": [
                    {"id": "t-research", "class": "topic", "title": "競品分析",
                     "labels": ["重要"],
                     "markers": [{"markerId": "priority-1"}],
                     "notes": {"plain": {"content": "先看 XMind 與 MindNode"},
                               "html": {"content": {"paragraphs": []}}},
                     "children": {"attached": [
                         {"id": "t-research-1", "class": "topic", "title": "XMind"},
                         {"id": "t-research-2", "class": "topic", "title": "MindNode"},
                     ]}},
                    {"id": "t-feature", "class": "topic", "title": "功能需求",
                     "structureClass": "org.xmind.ui.logic.right",
                     "href": "xmind:#t-tech",
                     "boundaries": [{"id": "b1", "title": "核心", "range": "(0,1)"}],
                     "summaries": [{"id": "s1", "range": "(0,2)", "topicId": "t-summary"}],
                     "children": {"attached": [
                         {"id": "t-feature-1", "class": "topic", "title": "讀取 .xmind"},
                         {"id": "t-feature-2", "class": "topic", "title": "畫布編輯"},
                         {"id": "t-feature-3", "class": "topic", "title": "匯出 PNG"},
                     ]}},
                    {"id": "t-tech", "class": "topic", "title": "技術選型",
                     "branch": "folded",
                     "children": {"attached": [
                         {"id": "t-tech-1", "class": "topic", "title": "SwiftUI"},
                         {"id": "t-tech-2", "class": "topic", "title": "Canvas"},
                     ]}},
                    {"id": "t-summary", "class": "topic", "title": "三項核心功能"},
                ],
                "detached": [
                    {"id": "t-free", "class": "topic", "title": "自由主題：想法",
                     "position": {"x": 420, "y": -180},
                     "children": {"attached": [
                         {"id": "t-free-1", "class": "topic", "title": "子想法"},
                     ]}},
                ],
            },
            # Unknown XMind-specific field: must survive roundtrip.
            "extensions": [{"provider": "org.xmind.ui.task",
                            "content": {"status": "todo", "progress": 0.5}}],
        },
        "relationships": [
            {"id": "rel1", "end1Id": "t-feature", "end2Id": "t-tech",
             "title": "相依",
             "controlPoints": {"0": {"x": 10, "y": 20}, "1": {"x": 30, "y": 40}}},
        ],
    },
    {
        "id": "sheet2",
        "class": "sheet",
        "title": "時程",
        "theme": {},
        "rootTopic": {
            "id": "root2", "class": "topic", "title": "上架時程",
            "structureClass": "org.xmind.ui.timeline.horizontal",
            "children": {"attached": [
                {"id": "t-q1", "class": "topic", "title": "Q1 核心"},
                {"id": "t-q2", "class": "topic", "title": "Q2 UI"},
            ]},
        },
    },
]

modern_metadata = {
    "creator": {"name": "XMind", "version": "24.01"},
    "dataStructureVersion": "3",
    "layoutEngineVersion": "5",
    "activeSheetId": "sheet2",
}

with zipfile.ZipFile(OUT / "sample-modern.xmind", "w", zipfile.ZIP_DEFLATED) as z:
    z.writestr("mimetype", "application/vnd.xmind.workbook")
    z.writestr("content.json", json.dumps(modern_content, ensure_ascii=False))
    z.writestr("metadata.json", json.dumps(modern_metadata, ensure_ascii=False))
    z.writestr("manifest.json", json.dumps({"file-entries": {
        "content.json": {"media-type": "application/json"},
        "metadata.json": {"media-type": "application/json"},
        "Thumbnails/thumbnail.png": {"media-type": "image/png"},
        "resources/placeholder.txt": {"media-type": "text/plain"},
    }}))
    z.writestr("Thumbnails/thumbnail.png", PNG_1PX)
    z.writestr("resources/placeholder.txt", "resource-bytes")

legacy_xml = """<?xml version="1.0" encoding="UTF-8" standalone="no"?>
<xmap-content xmlns="urn:xmind:xmap:xmlns:content:2.0"
              xmlns:fo="http://www.w3.org/1999/XSL/Format"
              xmlns:svg="http://www.w3.org/2000/svg"
              xmlns:xhtml="http://www.w3.org/1999/xhtml"
              xmlns:xlink="http://www.w3.org/1999/xlink" version="2.0">
  <sheet id="lsheet1">
    <topic id="lroot" structure-class="org.xmind.ui.map.clockwise" style-id="style1">
      <title>舊版產品規劃</title>
      <children>
        <topics type="attached">
          <topic id="lt1">
            <title>競品分析</title>
            <labels><label>重要</label></labels>
            <marker-refs><marker-ref marker-id="priority-2"/></marker-refs>
            <notes><plain>舊版備註</plain></notes>
            <children><topics type="attached">
              <topic id="lt1-1"><title>XMind 8</title></topic>
            </topics></children>
          </topic>
          <topic id="lt2" branch="folded" xlink:href="xmind:#lt1">
            <title>功能需求</title>
            <boundaries><boundary id="lb1" range="(0,1)"><title>核心</title></boundary></boundaries>
            <summaries><summary id="ls1" range="(0,1)" topic-id="lt-summary"/></summaries>
            <children><topics type="attached">
              <topic id="lt2-1"><title>讀取檔案</title></topic>
              <topic id="lt2-2"><title>編輯畫布</title></topic>
            </topics></children>
          </topic>
          <topic id="lt-summary"><title>概要主題</title></topic>
        </topics>
        <topics type="detached">
          <topic id="lt-free">
            <title>舊版自由主題</title>
            <position svg:x="300" svg:y="-120"/>
          </topic>
        </topics>
      </children>
    </topic>
    <title>舊版總覽</title>
    <relationships>
      <relationship id="lrel1" end1="lt1" end2="lt2"><title>相關</title></relationship>
    </relationships>
  </sheet>
  <styles>
    <style id="style1" type="topic">
      <topic-properties svg:fill="#ff453a" fo:font-size="16pt" fo:font-weight="bold"/>
    </style>
  </styles>
</xmap-content>
"""

with zipfile.ZipFile(OUT / "sample-legacy.xmind", "w", zipfile.ZIP_DEFLATED) as z:
    z.writestr("mimetype", "application/vnd.xmind.workbook")
    z.writestr("content.xml", legacy_xml)
    z.writestr("meta.xml", '<?xml version="1.0"?><meta xmlns="urn:xmind:xmap:xmlns:meta:2.0"/>')
    z.writestr("META-INF/manifest.xml",
               '<?xml version="1.0"?><manifest xmlns="urn:xmind:xmap:xmlns:manifest:1.0"/>')
    z.writestr("Thumbnails/thumbnail.png", PNG_1PX)

print("wrote", sorted(p.name for p in OUT.iterdir()))
