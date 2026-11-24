# Nitrogen Helpers

The retained Objective-C and Objective-C++ helpers in `Sources` are compiled
directly into the Horos application by the main Xcode project. Nitrogen is not
built, linked, or embedded as a separate framework.

`Resources/PopUpArrows.png` is still bundled by Horos and used by `N2PopUpButton`.
Keep this resource and the source/header search paths in the main project.

The obsolete standalone framework project, its private build metadata, and its
OCUnit test target have been retired. Source and project integration checks live
in `Scripts/test_nitrogen_cleanup.py` at the repository root.
