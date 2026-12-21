//
//  NobuBridgeDeclarations.swift
//  MangaShelf
//
//  Declares the C functions of Nobuyomi's extension runtime (NobuJVM.h and
//  NobuHostServices.h in ExtensionRuntime/) for Swift, without a bridging header:
//  the same symbols and C types, found by the linker in the C files beside this.
//

import Foundation

@_silgen_name("nobu_jvm_is_bundled")
func nobu_jvm_is_bundled() -> Bool

@_silgen_name("nobu_jvm_start")
func nobu_jvm_start(
    _ classPath: UnsafePointer<CChar>?,
    _ dataDirectory: UnsafePointer<CChar>?,
    _ tmpDirectory: UnsafePointer<CChar>?,
    _ maxHeapMB: Int32
) -> UnsafeMutablePointer<CChar>?

@_silgen_name("nobu_jvm_call")
func nobu_jvm_call(
    _ method: UnsafePointer<CChar>?,
    _ paramsJSON: UnsafePointer<CChar>?
) -> UnsafeMutablePointer<CChar>?

@_silgen_name("nobu_jvm_free")
func nobu_jvm_free(_ string: UnsafeMutablePointer<CChar>?)

@_silgen_name("nobu_install_image_services")
func nobu_install_image_services()

/// Handles a web view command (a method and JSON parameters). Called on Java threads.
@_silgen_name("nobu_set_web_handler")
func nobu_set_web_handler(
    _ handler: @convention(c) (UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Void
)

/// Opens a TLS connection; returns "handle\tversion\tcipher\talpn\tcertificates" or "!" and why.
@_silgen_name("nobu_set_tls_handlers")
func nobu_set_tls_handlers(
    _ open: @convention(c) (
        UnsafePointer<CChar>?, Int32, UnsafePointer<CChar>?, UnsafePointer<CChar>?, Int32
    ) -> UnsafeMutablePointer<CChar>?,
    _ read: @convention(c) (Int64, UnsafeMutableRawPointer?, Int32, Int32) -> Int32,
    _ write: @convention(c) (Int64, UnsafeRawPointer?, Int32) -> Int32,
    _ close: @convention(c) (Int64) -> Void
)
