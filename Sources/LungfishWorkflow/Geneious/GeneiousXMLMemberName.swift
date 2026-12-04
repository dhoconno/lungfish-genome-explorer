import Foundation

/// Whether a file in a Geneious export may be Geneious XML by its name: `.geneious`, `.xml`, or `.geneious.partial`,
/// the name Geneious gives the one XML file in many of its own finished exports (GENEIOUS-PARTIAL-MEMBER-NAME). The
/// scanner and the decoder both ask this, so they never disagree about which files to read. Each still checks that
/// the file starts with `<geneious`, so a stray `.partial` file is not read as Geneious XML.
func isGeneiousXMLMemberName(_ url: URL) -> Bool {
    let name = url.lastPathComponent.lowercased()
    return name.hasSuffix(".geneious") || name.hasSuffix(".xml") || name.hasSuffix(".geneious.partial")
}
