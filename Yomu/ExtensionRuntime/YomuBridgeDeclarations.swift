//
//  YomuBridgeDeclarations.swift
//  Yomu
//
//  Declares the C functions of Yomu's extension runtime (YomuJVM.h and
//  YomuHostServices.h in ExtensionRuntime/) for Swift, without a bridging header:
//  the same symbols and C types, found by the linker in the C files beside this.
//

import Foundation

@_silgen_name("yomu_jvm_is_bundled")
func yomu_jvm_is_bundled() -> Bool

@_silgen_name("yomu_jvm_start")
func yomu_jvm_start(
    _ classPath: UnsafePointer<CChar>?,
    _ dataDirectory: UnsafePointer<CChar>?,
    _ tmpDirectory: UnsafePointer<CChar>?,
    _ maxHeapMB: Int32
) -> UnsafeMutablePointer<CChar>?

@_silgen_name("yomu_jvm_call")
func yomu_jvm_call(
    _ method: UnsafePointer<CChar>?,
    _ paramsJSON: UnsafePointer<CChar>?
) -> UnsafeMutablePointer<CChar>?

@_silgen_name("yomu_jvm_free")
func yomu_jvm_free(_ string: UnsafeMutablePointer<CChar>?)

@_silgen_name("yomu_install_image_services")
func yomu_install_image_services()

/// Handles a web view command (a method and JSON parameters). Called on Java threads.
@_silgen_name("yomu_set_web_handler")
func yomu_set_web_handler(
    _ handler: @convention(c) (UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Void
)

/// Opens a TLS connection; returns "handle\tversion\tcipher\talpn\tcertificates" or "!" and why.
@_silgen_name("yomu_set_tls_handlers")
func yomu_set_tls_handlers(
    _ open: @convention(c) (
        UnsafePointer<CChar>?, Int32, UnsafePointer<CChar>?, UnsafePointer<CChar>?, Int32
    ) -> UnsafeMutablePointer<CChar>?,
    _ read: @convention(c) (Int64, UnsafeMutableRawPointer?, Int32, Int32) -> Int32,
    _ write: @convention(c) (Int64, UnsafeRawPointer?, Int32) -> Int32,
    _ close: @convention(c) (Int64) -> Void
)
