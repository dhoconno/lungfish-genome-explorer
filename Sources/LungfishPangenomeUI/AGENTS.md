# LungfishPangenomeUI

PangenomeWorkspace shares model state between the existing Lungfish project viewer and inspector. LungfishApp owns the File import command, sidebar, PangenomeSurface and inspector tabs. Require an open project. The data belongs in an atomic .lungfishpan folder. Use the existing LGE typography, table and selection styles. Never present a separate pangenome window.

Keep parsing, bundle storage and export semantics in IO, with LungfishWorkflow providing export provenance. A path step is a visit, and a W fragment is a recorded traversal. Never merge visits on segment ID. Test in LungfishPangenomeUITests, LungfishIOTests and PangenomeRouteTests.

Any new supporting software or databases must be registered through LGE’s plug-in registry and surfaced through Plugin Manager. Resolve availability, version, installation and removal through the existing pack and database services. Never download a mapper, converter, database or index from a viewer or follow imported resource URLs. The current reader requires no new software pack or database.
