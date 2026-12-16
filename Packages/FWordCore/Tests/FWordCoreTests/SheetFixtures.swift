import Foundation

/// Test fixtures for sheet import. The .mxl archive and DEFLATE streams were made with
/// Python's zipfile/zlib so the Swift decoder is checked against an independent encoder.
enum SheetFixtures {
    /// TAB-only part in the style of a Guitar Pro export: Drop D, capo 2, 3/4, D minor.
    static let tabOnly = #"""
<?xml version="1.0" encoding="UTF-8"?>
<score-partwise version="3.0">
  <work><work-title>Tab Fixture</work-title></work>
  <part-list><score-part id="P1"><part-name>Steel Guitar</part-name></score-part></part-list>
  <part id="P1">
    <measure number="1">
      <attributes>
        <divisions>4</divisions>
        <key><fifths>-1</fifths><mode>minor</mode></key>
        <time><beats>3</beats><beat-type>4</beat-type></time>
        <clef><sign>TAB</sign><line>5</line></clef>
        <staff-details>
          <staff-lines>6</staff-lines>
          <staff-tuning line="1"><tuning-step>D</tuning-step><tuning-octave>2</tuning-octave></staff-tuning>
          <staff-tuning line="2"><tuning-step>A</tuning-step><tuning-octave>2</tuning-octave></staff-tuning>
          <staff-tuning line="3"><tuning-step>D</tuning-step><tuning-octave>3</tuning-octave></staff-tuning>
          <staff-tuning line="4"><tuning-step>G</tuning-step><tuning-octave>3</tuning-octave></staff-tuning>
          <staff-tuning line="5"><tuning-step>B</tuning-step><tuning-octave>3</tuning-octave></staff-tuning>
          <staff-tuning line="6"><tuning-step>E</tuning-step><tuning-octave>4</tuning-octave></staff-tuning>
          <capo>2</capo>
        </staff-details>
      </attributes>
      <sound tempo="140"/>
      <note><pitch><step>G</step><octave>3</octave></pitch><duration>4</duration><voice>1</voice><type>quarter</type>
        <notations><technical><string>4</string><fret>3</fret><hammer-on type="start">H</hammer-on></technical></notations></note>
      <note><pitch><step>A</step><octave>3</octave></pitch><duration>2</duration><voice>1</voice><type>eighth</type>
        <notations><technical><string>4</string><fret>5</fret><hammer-on type="stop"/><pull-off type="start">P</pull-off></technical></notations></note>
      <note><pitch><step>G</step><octave>3</octave></pitch><duration>2</duration><voice>1</voice><type>eighth</type>
        <notations><technical><string>4</string><fret>3</fret><pull-off type="stop"/></technical></notations></note>
      <note><pitch><step>A</step><octave>4</octave></pitch><duration>4</duration><voice>1</voice><type>quarter</type>
        <notations><technical><string>2</string><fret>8</fret><bend><bend-alter>1</bend-alter></bend></technical></notations></note>
    </measure>
    <measure number="2">
      <note><pitch><step>E</step><octave>2</octave></pitch><duration>4</duration><voice>1</voice><type>quarter</type>
        <notations><technical><string>6</string><fret>0</fret><other-technical>P.M.</other-technical></technical></notations></note>
      <note><pitch><step>E</step><octave>4</octave></pitch><duration>4</duration><voice>1</voice><type>quarter</type>
        <notations><technical><string>3</string><fret>7</fret></technical><slide type="start" line-type="solid"/></notations></note>
      <note><pitch><step>F</step><alter>1</alter><octave>4</octave></pitch><duration>4</duration><voice>1</voice><type>quarter</type>
        <notations><slide type="stop" line-type="solid"/><technical><string>3</string><fret>9</fret></technical></notations></note>
    </measure>
  </part>
</score-partwise>
"""#

    /// tabOnly inside songs/tab.musicxml of a deflated .mxl with META-INF/container.xml.
    static let mxlDeflatedBase64 = "UEsDBBQAAAAIABF8kF0uQhWCJAAAACIAAAAIAAAAbWltZXR5cGVLLCjIyUxOLMnMz9Mvy0vRK0pNzi9KSSxK1cstLc5MrsjNAQBQSwMEFAAAAAgAEXyQXbmPDx2HAAAAswAAABYAAABNRVRBLUlORi9jb250YWluZXIueG1sTY4xEsIgEEV7T8HQOgTtLCDpPIEeYIVN3BmyywDJ6O2NjbH7xf/vfTe85qRWLJWEvT53J62Qg0Tiyev77WoueugPLgg3IMbSuyLSRkpY96jGJSWToT29rsJTtQ0e3bxUChteqxkjgWnvjF5DzokCtM1nV45dwSAlQsFf//jd2N7ZP5PdD3wAUEsDBBQAAAAIABF8kF37XjEnuwIAAE4MAAASAAAAc29uZ3MvdGFiLm11c2ljeG1sxVfbTtwwEH3nK6K8B8PuQlvJawQq0JdKSKUf4E0mxCKx02SywN937FycDdeFsn1JPDOeyzkZTxJ+cl/kwRqqWhm9DA/3D8IAdGwSpW+W4e/ri+hreCL2eB2bCqJSVninavAOc3IQe0HA70x1K9w1QoU5iGu5Ci7UPTYVcDbSt4LzseGiXNUoRvEDlSzDq8NQtGYtCxC/ECAPLhuFsuLM6znzfqIzuHh99CEYKUhVgKypnkA3xQoqgtsZyCQRK7VqEOpeRcpErZXFWYsFZ17wG27hQfBUpZjVIjrkrFvywiQgCqUNlevWnNmt3hGVLX8FEmsx56xdODnChxJsPi9w5rZ77ziHlDhTN1pcn54RC3bFc6VBHHHm7py5Td6nRpmmUQIoVT6CMFisVy2OKdhIfLwNG02tEViz44+3iqhGKMV3qnQk9jYTo1yDmA3WTtHnarWvJZtNkp1+ZrL5VsjmH0u2mCS7/MxkR5NkZ5+Z7HiS7PzFZIstksWyNPYhu7vvcvZkm3P2+Hjz2jQ6CRCK0lAnLw5CNpi0QUpeKowzOmbdI2kr9rwMNXb7kqaSSPPBzYp+zddGxSBoNLQL7g70n4ZmE9BscJKvnvI6NxoFCHGmVSxzW0Bl0S9sCW7F0wrQluDuPJNFAVVkdGDDLUOioMJQ/OBssNgR4gOyUR7msD4P/HQL4LNXgYO6yTD7GO6j53Gbkh4iL5s8j0yabtJxRfV2hvezsU0b7IaNoQseoW7J+FfPfbH7hp9NoH7toa5AJ+01kjmFtdlGUiu8CTq9ndtPgmc+EGbhCxSdTyia7Z6i4wlFBz1FBjM6Gt7hav/nPpU30b67O6bQ/0N3zCfQv/TQx5jqXCWwMQfciynqNIbM7pBsAf2ihz60Xtd1u6JiExOd8ichvU7Yt6cIe8s5aT+06aeAbf4ViL2/UEsBAhQDFAAAAAgAEXyQXS5CFYIkAAAAIgAAAAgAAAAAAAAAAAAAAIABAAAAAG1pbWV0eXBlUEsBAhQDFAAAAAgAEXyQXbmPDx2HAAAAswAAABYAAAAAAAAAAAAAAIABSgAAAE1FVEEtSU5GL2NvbnRhaW5lci54bWxQSwECFAMUAAAACAARfJBd+14xJ7sCAABODAAAEgAAAAAAAAAAAAAAgAEFAQAAc29uZ3MvdGFiLm11c2ljeG1sUEsFBgAAAAADAAMAugAAAPADAAAAAA=="

    /// The text DEFLATE vectors decode to.
    static let inflateText: String = (0..<2000).map { "n\($0 % 37) " }.joined()
    static let inflateStored600Base64 = "AVgCp/1uMCBuMSBuMiBuMyBuNCBuNSBuNiBuNyBuOCBuOSBuMTAgbjExIG4xMiBuMTMgbjE0IG4xNSBuMTYgbjE3IG4xOCBuMTkgbjIwIG4yMSBuMjIgbjIzIG4yNCBuMjUgbjI2IG4yNyBuMjggbjI5IG4zMCBuMzEgbjMyIG4zMyBuMzQgbjM1IG4zNiBuMCBuMSBuMiBuMyBuNCBuNSBuNiBuNyBuOCBuOSBuMTAgbjExIG4xMiBuMTMgbjE0IG4xNSBuMTYgbjE3IG4xOCBuMTkgbjIwIG4yMSBuMjIgbjIzIG4yNCBuMjUgbjI2IG4yNyBuMjggbjI5IG4zMCBuMzEgbjMyIG4zMyBuMzQgbjM1IG4zNiBuMCBuMSBuMiBuMyBuNCBuNSBuNiBuNyBuOCBuOSBuMTAgbjExIG4xMiBuMTMgbjE0IG4xNSBuMTYgbjE3IG4xOCBuMTkgbjIwIG4yMSBuMjIgbjIzIG4yNCBuMjUgbjI2IG4yNyBuMjggbjI5IG4zMCBuMzEgbjMyIG4zMyBuMzQgbjM1IG4zNiBuMCBuMSBuMiBuMyBuNCBuNSBuNiBuNyBuOCBuOSBuMTAgbjExIG4xMiBuMTMgbjE0IG4xNSBuMTYgbjE3IG4xOCBuMTkgbjIwIG4yMSBuMjIgbjIzIG4yNCBuMjUgbjI2IG4yNyBuMjggbjI5IG4zMCBuMzEgbjMyIG4zMyBuMzQgbjM1IG4zNiBuMCBuMSBuMiBuMyBuNCBuNSBuNiBuNyBuOCBuOSBuMTAgbjExIG4xMiBuMTMgbjE="
    static let inflateFixedBase64 = "yzNQyDNUyDNSyDNWyDNRyDNVyDNTyDNXyLNQyLMESoGkgfKGQAWGQBWGQCWGQDWGQEWGQFWGQGWGQHVGQHVGIHOA6oyA6oyA6oyA6oyA6oyA6oyA6oyA6oyB6oyB6oxBFgLVGQPVGQPVGQPVjbpk1CWjLhl1yahLRl0y6pJRl4y6ZNQloy4ZdcmoS0ZdMuqSUZeMumTUJaMuGXXJqEtGXTLqklGXjLpk1CWjLhl1CY1dAgA="
    static let inflateDynamicBase64 = "7c6xFQNRCMTAVijhAPvsa2r7D61fhDPFqweTq9KVqWzlVXlX7sqn8q08TGdmb4KmaJKmaaKmarKmG7o5d+iGbuiGbuiGbuiGbumWbs9DuqVbuqVTokSJEiVKlChRokSJEiVKlChRokSJEiVKlChRokSJkj9Lfg=="
}
