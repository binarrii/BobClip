# BobClip

[English](../../README.md) | [简体中文](README.zh-Hans.md) | [繁體中文](README.zh-Hant.md) | **Español**

> **BobClip** es una alternativa gratuita y de código abierto a **PopClip** para macOS: una barra emergente nativa y ligera para selección de texto y ejecución de extensiones, desarrollada con Swift 6 (`macOS 13.5+`, AppKit + SwiftUI + JavaScriptCore + CoreData).

<a href="https://ko-fi.com/angelasimmons"><picture><source media="(prefers-color-scheme: dark)" srcset="https://storage.ko-fi.com/cdn/kofi3.png?v=3"><img src="https://storage.ko-fi.com/cdn/kofi2.png?v=3" height="36" alt="Buy Me a Coffee at ko-fi.com"></picture></a>

<p align="center">
  <a href="https://bobclip.skyviiew.com/es/">
    <img src="../assets/builtin-actions-demo.gif" width="840" alt="Demostración de acciones integradas de BobClip">
  </a>
  <br>
  <sub>Las 8 acciones integradas, NextAI Translator y atajos con modificadores — <a href="https://bobclip.skyviiew.com/es/">ver la demostración interactiva a 60 fps en bobclip.skyviiew.com ↗</a></sub>
</p>

## Características principales

- **Barra emergente nativa al seleccionar texto**: Muestra automáticamente una barra flotante encima o debajo del texto seleccionado en cualquier aplicación de macOS (compatible con doble clic, arrastre, Mayús+clic, pulsación prolongada y barra de direcciones del navegador).
- **Acciones integradas esenciales**: Incluye de serie Copiar (mantén Mayús para texto sin formato), Cortar, Pegar, Consultar diccionario, Abrir enlace, Mostrar en el Finder, Búsqueda web y Corrección ortográfica, además de la extensión integrada **NextAI Translator**.
- **Motor de acciones extensible**: Compatible con JavaScript / TypeScript, scripts de Shell, AppleScript, Atajos (Shortcuts), plantillas URL y Servicios de macOS, con detección instantánea de fragmentos `#bobclip` y edición visual.
- **Multilingüe y personalizable**: Interfaz localizada en Español, English, 简体中文 y 繁體中文, con temas, tamaños, radio de esquina, atajos globales y reglas por aplicación o sitio web.
- **Monitorización segura sin bloqueos**: Prioriza observadores globales asíncronos y no bloqueantes mediante `NSEvent` sin instalar hooks bloqueantes; revoca y degrada inmediatamente los monitores privilegiados si se retira el permiso, con sincronización en vivo y restablecimiento de permisos en un clic.

## Instalación

Descarga el DMG universal más reciente (`BobClip-1.2.3-universal.dmg`, Apple silicon e Intel, `macOS 13.5+`) desde [GitHub Releases](https://github.com/binarrii/BobClip/releases/latest) o en la web oficial [bobclip.skyviiew.com](https://bobclip.skyviiew.com/).

1. Abre el archivo `.dmg` descargado y arrastra **BobClip** a **Aplicaciones**.
2. Concede el permiso de **Accesibilidad** en **Ajustes del Sistema → Privacidad y seguridad → Accesibilidad** cuando se te solicite.
3. Las versiones de GitHub usan firma ad-hoc sin notarización de Apple; si macOS bloquea la primera apertura, abre **Ajustes del Sistema → Privacidad y seguridad → Abrir de todos modos** ([guía de Apple](https://support.apple.com/es-es/102445)).

## Arquitectura modular

BobClip está organizado en módulos desacoplados en Swift 6 conectados mediante protocolos y modelos compartidos en `BobClipCore`:

```text
                  ┌─────────────────────┐
                  │       BobClip       │  (.app bundle / SPM entry)
                  └──────────┬──────────┘
                             │
                  ┌──────────▼──────────┐
                  │      AppShell       │  (Coordinator, wiring, lifecycle)
                  └─┬───┬──────┬─────┬──┘
        ┌───────────┘   │      │     └───────────┐
        ▼               ▼      ▼                 ▼
┌───────────────┐ ┌──────────┐ ┌──────────┐ ┌──────────────────┐
│SelectionEngine│ │Extensions│ │ UISystem │ │ PlatformServices │
│               │ │ Runtime  │ │          │ │                  │
└───────┬───────┘ └────┬─────┘ └────┬─────┘ └────────┬─────────┘
        └──────────────┴─────┬──────┴────────────────┘
                             ▼
                  ┌─────────────────────┐
                  │     BobClipCore     │  (Models, protocols, utilities)
                  └─────────────────────┘
```

### Procesos auxiliares

- **`BobClipScriptRunner.xpc`** (`com.bobclip.app.script-runner`): Servicio XPC independiente en `Contents/XPCServices/` para ejecutar AppleScript, scripts de Shell y Atajos.
- **`BobClipEventMonitor`**: Binario auxiliar dedicado en `Contents/MacOS/Helper/` para la captura de eventos de entrada de baja latencia.

## Compilación y pruebas

### Swift Package Manager

```bash
swift build
swift test
swift test --filter BobClipCoreTests
```

### XcodeGen & Xcode

```bash
xcodegen generate
xcodebuild -project BobClip.xcodeproj -scheme BobClip -configuration Release CODE_SIGNING_ALLOWED=NO build
# O compila la app Release universal (arm64 + x86_64) con firma ad-hoc:
./Scripts/build-release.sh
```

## Licencia y notas

Publicado bajo la licencia [MIT + NO CLAUDE License (`MITNC-1.0`)](../../LICENSE) (`SPDX-License-Identifier: LicenseRef-MITNC-1.0`).

BobClip está implementado desde cero siguiendo la documentación pública del SDK de macOS y las APIs nativas del sistema.
