//
//  CWLRootsSystem.h
//  swift-linux-shell
//
//  The system's wlroots, found with pkg-config. This module exists so
//  SwiftPM passes wlroots' include and library paths to CWLRoots; Swift
//  code imports CWLRoots, never this, and never sees wlroots' headers.
//
//  One wlroots release is pinned: 0.18, the one Debian 13 ships, or with
//  SceneFX 0.20, the one it's for. Package.swift names it.
//

#ifndef C_WLROOTS_SYSTEM_H
#define C_WLROOTS_SYSTEM_H
#endif
