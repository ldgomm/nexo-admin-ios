//
//  AdminFoundationModels.swift
//  Nexo Admin
//
//  Created by José Ruiz on 21/5/26.
//

import Foundation

struct AdminBusinessContext: Equatable, Sendable {
    let user: AdminBusinessContextUser
    let organization: AdminBusinessContextOrganization
    let branches: [AdminBusinessContextBranch]
    let activeBranchId: String?
    let activities: [AdminBusinessContextActivity]
    let activeModules: [String]
    let effectivePermissions: Set<String>
    let catalogRevision: String
    let taxConfigurationRevision: String
    let realtime: AdminBusinessContextRealtime

    var activeModuleSet: Set<String> {
        Set(activeModules)
    }

    var activeBranch: AdminBusinessContextBranch? {
        guard let activeBranchId else { return branches.first(where: \.main) ?? branches.first }
        return branches.first { $0.id == activeBranchId }
    }

    var displayName: String {
        organization.commercialName.isEmpty ? organization.legalName : organization.commercialName
    }
}

struct AdminBusinessContextUser: Equatable, Sendable {
    let id: String
    let displayName: String
    let email: String
}

struct AdminBusinessContextOrganization: Equatable, Sendable {
    let id: String
    let legalName: String
    let commercialName: String
    let countryCode: String
    let taxId: String
    let defaultCurrency: String
    let timezone: String
}

struct AdminBusinessContextBranch: Identifiable, Equatable, Sendable {
    let id: String
    let code: String
    let name: String
    let type: String
    let status: String
    let main: Bool
}

struct AdminBusinessContextActivity: Identifiable, Equatable, Sendable {
    let id: String
    let activityType: String
    let workflowMode: String
    let status: String
    let requiresScheduling: Bool
}

struct AdminBusinessContextRealtime: Equatable, Sendable {
    let enabled: Bool
    let sseUrl: String
}

struct AdminResolvedModule: Identifiable, Equatable, Sendable {
    var id: String { code }

    let code: String
    let name: String
    let category: String
    let status: String
    let active: Bool
    let source: String
    let dependencies: [String]
    let compatibleActivityTypes: [String]
    let defaultWorkflowModes: [String]
    let permissions: [String]
    let screens: [String]
    let events: [String]
    let blockedReasons: [String]

    var canBeEnabled: Bool {
        blockedReasons.isEmpty && status.nexoNormalizedKey != "deprecated"
    }

    var categoryTitle: String {
        category.nexoReadableKey
    }

    var statusTitle: String {
        status.nexoReadableKey
    }

    var activeTitle: String {
        active ? "Activo" : "Inactivo"
    }
}

struct AdminModuleReadinessItem: Identifiable, Equatable, Sendable {
    var id: String { code }

    let code: String
    let ready: Bool
    let active: Bool
    let missingDependencies: [String]
    let warnings: [String]
    let blockers: [String]

    var hasProblems: Bool {
        !missingDependencies.isEmpty || !warnings.isEmpty || !blockers.isEmpty
    }
}

struct AdminModulesResult: Equatable, Sendable {
    let organizationId: String
    let modules: [AdminResolvedModule]
}

struct AdminModuleReadinessResult: Equatable, Sendable {
    let organizationId: String
    let readiness: [AdminModuleReadinessItem]
}

struct AdminFoundationSnapshot: Equatable, Sendable {
    let context: AdminBusinessContext
    let modules: [AdminResolvedModule]
    let readiness: [AdminModuleReadinessItem]

    var activeModules: [AdminResolvedModule] {
        modules.filter(\.active).sortedByCode
    }

    var inactiveModules: [AdminResolvedModule] {
        modules.filter { !$0.active }.sortedByCode
    }

    var blockedModules: [AdminResolvedModule] {
        modules.filter { !$0.blockedReasons.isEmpty }.sortedByCode
    }

    var readinessByCode: [String: AdminModuleReadinessItem] {
        Dictionary(uniqueKeysWithValues: readiness.map { ($0.code, $0) })
    }

    var operationalSummary: String {
        "\(activeModules.count) módulos activos · \(context.branches.count) sucursales · \(context.activities.count) actividades"
    }
}

struct AdminFoundationModuleActionDraft: Equatable, Sendable {
    var moduleCode = ""
    var reason = "Actualizar módulo desde Nexo Admin iOS"
    var enable = true
}

extension Array where Element == AdminResolvedModule {
    var sortedByCode: [AdminResolvedModule] {
        sorted { $0.code.localizedCaseInsensitiveCompare($1.code) == .orderedAscending }
    }
}

extension String {
    var nexoNormalizedKey: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
    }

    var nexoReadableKey: String {
        let normalized = nexoNormalizedKey
        if normalized.isEmpty { return "—" }
        return normalized
            .split(separator: "_")
            .map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }
            .joined(separator: " ")
    }
}

// D321_WIRE_BEGIN
import Foundation

enum AdminFoundationControlError: Error, Equatable, LocalizedError, Sendable {
    case invalidResponse, contextChanged, unavailable, rejected(Int)
    var errorDescription: String? {
        switch self {
        case .rejected(401), .contextChanged: return "La sesión cambió. Vuelve a iniciar sesión para consultar los fundamentos."
        case .rejected(403): return "Acceso restringido. Tu sesión no permite consultar los fundamentos de esta organización."
        case .invalidResponse: return "La respuesta no pudo verificarse. Vuelve a actualizar."
        default: return "No se pudo consultar el estado. Revisa la conexión y vuelve a actualizar."
        }
    }
}
struct AdminFoundationControlWorkspace: Decodable, Equatable, Sendable {
    let schemaVersion: Int
    let organizationId: String
    let actorMembershipId: String
    let readOnly: Bool
    let foundations: [AdminFoundationControlItem]
    func validate(organization: String, code: String? = nil) throws {
        let expected = code.map { [$0] } ?? (1...11).map { String(format: "F%02d", $0) }
        guard schemaVersion == 1, readOnly, !organization.isEmpty, organizationId == organization,
              !actorMembershipId.isEmpty, foundations.map(\.code) == expected else {
            throw AdminFoundationControlError.invalidResponse
        }
        for item in foundations { try item.validate() }
    }
}
struct AdminFoundationControlItem: Decodable, Identifiable, Equatable, Sendable {
    let code: String
    let canonicalOwner: String
    let contractVersion: Int
    let contractCurrent: Bool
    let relations: [AdminFoundationControlRelation]
    let controls: [AdminFoundationControlVersion]
    let controlHistoryTruncated: Bool
    var id: String { code }
    var title: String {
        switch code {
        case "F01": return "Aprobaciones"
        case "F02": return "Unidades y conversiones"
        case "F03": return "Estados y reservas"
        case "F04": return "Calendarios y tareas"
        case "F05": return "Eventos y reintentos"
        case "F06": return "Calidad e importaciones"
        case "F07": return "Numeración operativa"
        case "F08": return "Notas y evidencias"
        case "F09": return "Campos personalizados"
        case "F10": return "Dependencias y activación"
        case "F11": return "Retención y restauración"
        default: return code
        }
    }
    var verifiable: Bool { contractCurrent && relations.allSatisfy(\.available) }
    var hasOrganizationRecords: Bool { relations.contains { ($0.count ?? 0) > 0 } }
    func validate() throws {
        guard (1...11).map({ String(format: "F%02d", $0) }).contains(code), !canonicalOwner.isEmpty,
              contractVersion > 0, !relations.isEmpty, relations.count <= 16,
              Set(relations.map(\.relation)).count == relations.count, controls.count <= 20,
              Set(controls.map(\.version)).count == controls.count,
              controls.map(\.version) == controls.map(\.version).sorted(by: >),
              !controlHistoryTruncated || controls.count == 20 else { throw AdminFoundationControlError.invalidResponse }
        for row in relations {
            if row.boundaryOnly {
                guard code == "F07", row.relation == "documents.fiscal_sequences", row.count == nil, !row.truncated else {
                    throw AdminFoundationControlError.invalidResponse
                }
            } else {
                guard row.relation.hasPrefix("foundation.") || row.relation.hasPrefix("integration.") else {
                    throw AdminFoundationControlError.invalidResponse
                }
                if row.available {
                    guard let count = row.count, (0...10000).contains(count), !row.truncated || count == 10000 else {
                        throw AdminFoundationControlError.invalidResponse
                    }
                } else if row.count != nil || row.truncated { throw AdminFoundationControlError.invalidResponse }
            }
        }
        for row in controls {
            guard row.version > 0, ["DRAFT","ACTIVE","SUPERSEDED","RETIRED"].contains(row.status),
                  !row.createdAt.isEmpty, row.configurationHash.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil else {
                throw AdminFoundationControlError.invalidResponse
            }
        }
    }
}
struct AdminFoundationControlRelation: Decodable, Identifiable, Equatable, Sendable {
    let relation: String
    let available: Bool
    let boundaryOnly: Bool
    let count: Int?
    let truncated: Bool
    var id: String { relation }
}
struct AdminFoundationControlVersion: Decodable, Identifiable, Equatable, Sendable {
    let version: Int
    let status: String
    let createdAt: String
    let configurationHash: String
    var id: Int { version }
}
// D321_WIRE_END

@MainActor
protocol AdminFoundationControlRepository {
    func load(organizationId: String) async throws -> AdminFoundationControlWorkspace
}

// D322_WIRE_BEGIN
import Foundation
import CryptoKit

enum AdminConfigurationKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case unit = "UNIT_DEFINITION", conversion = "UNIT_CONVERSION", sequence = "OPERATIONAL_SEQUENCE", field = "CUSTOM_FIELD_DEFINITION"
    case workflow = "WORKFLOW_POLICY", lifecycle = "LIFECYCLE_POLICY", calendar = "BUSINESS_CALENDAR", retention = "RETENTION_POLICY"
    case capabilityState = "CAPABILITY_STATE", capabilityDependency = "CAPABILITY_DEPENDENCY"
    case jobRetry = "JOB_RETRY", eventReplay = "EVENT_REPLAY"
    case workflowApprover = "WORKFLOW_APPROVER", workflowApproverRevoke = "WORKFLOW_APPROVER_REVOKE"
    case workflowDelegate = "WORKFLOW_DELEGATE", workflowDelegateRevoke = "WORKFLOW_DELEGATE_REVOKE", workflowEscalate = "WORKFLOW_ESCALATE"
    case archivePolicy="ARCHIVE_POLICY",configurationArchive="CONFIGURATION_ARCHIVE",legalHoldPlace="LEGAL_HOLD_PLACE",legalHoldRelease="LEGAL_HOLD_RELEASE",archiveRestore="ARCHIVE_RESTORE"
    case evidencePolicy="EVIDENCE_POLICY",evidenceNoteAdd="EVIDENCE_NOTE_ADD",evidenceNoteEdit="EVIDENCE_NOTE_EDIT",evidenceAttachment="EVIDENCE_ATTACHMENT"
    case jobSchedule="JOB_SCHEDULE",jobExecute="JOB_EXECUTE",jobCancel="JOB_CANCEL",eventConsume="EVENT_CONSUME",eventReplayExecute="EVENT_REPLAY_EXECUTE"
    case packagingLevel="PACKAGING_LEVEL",scopedSequence="SCOPED_SEQUENCE",scopedField="SCOPED_FIELD_DEFINITION",tagDefinition="TAG_DEFINITION"
    case importStage="UNIT_IMPORT_STAGE",importApply="UNIT_IMPORT_APPLY",importReject="UNIT_IMPORT_REJECT"
    var isImport:Bool { [.importStage,.importApply,.importReject].contains(self) }
    var isDefinition:Bool { [.packagingLevel,.scopedSequence,.scopedField,.tagDefinition].contains(self) }
    var isExecution:Bool { [.jobSchedule,.jobExecute,.jobCancel,.eventConsume,.eventReplayExecute].contains(self) }
    var executionCodeLabel:String { switch self { case .jobSchedule:return "Código del plan";case .jobExecute:return "Identificador de la tarea";case .jobCancel:return "Identificador del plan";case .eventConsume:return "Identificador de la entrega";default:return "Identificador del replay aprobado" } }
    var isEvidence:Bool { [.evidencePolicy,.evidenceNoteAdd,.evidenceNoteEdit,.evidenceAttachment].contains(self) }
    var evidenceImmediate:Bool { isEvidence && self != .evidencePolicy }
    var evidenceCodeLabel:String { self == .evidencePolicy ? "Código: ADMIN_CONFIGURATION" : self == .evidenceNoteEdit ? "Identificador de la nota" : "Identificador de la versión de configuración" }
    var isArchive:Bool { [.archivePolicy,.configurationArchive,.legalHoldPlace,.legalHoldRelease,.archiveRestore].contains(self) }
    var archiveImmediate:Bool { isArchive && self != .archivePolicy }
    var archiveCodeLabel:String { self == .archivePolicy ? "Código de la política de archivo" : self == .configurationArchive ? "Identificador de la versión guardada" : self == .legalHoldRelease ? "Identificador de la retención legal" : "Identificador del archivo sellado" }
    var isWorkflowControl:Bool { [.workflowApprover,.workflowApproverRevoke,.workflowDelegate,.workflowDelegateRevoke,.workflowEscalate].contains(self) }
    var workflowImmediate:Bool { [.workflowApproverRevoke,.workflowDelegateRevoke,.workflowEscalate].contains(self) }
    var workflowCodeLabel:String { switch self { case .workflowApprover:return "Identificador de la política de aprobación";case .workflowDelegateRevoke:return "Identificador de la delegación";case .workflowEscalate:return "Identificador de la escalación pendiente";default:return "Identificador de la concesión de aprobación" } }
    var isRecovery:Bool { self == .jobRetry || self == .eventReplay }
    var isCapability:Bool { self == .capabilityState || self == .capabilityDependency }
    var routeGroup:String { switch self { case .importStage,.importApply,.importReject:return "imports"; case .packagingLevel,.scopedSequence,.scopedField,.tagDefinition:return "definitions"; case .jobSchedule,.jobExecute,.jobCancel,.eventConsume,.eventReplayExecute:return "executions"; case .evidencePolicy,.evidenceNoteAdd,.evidenceNoteEdit,.evidenceAttachment:return "evidence"; case .archivePolicy,.configurationArchive,.legalHoldPlace,.legalHoldRelease,.archiveRestore:return "archives"; case .workflowApprover,.workflowApproverRevoke,.workflowDelegate,.workflowDelegateRevoke,.workflowEscalate:return "workflows"; case .jobRetry,.eventReplay:return "recoveries"; case .capabilityState,.capabilityDependency:return "capabilities";case .workflow,.lifecycle,.calendar,.retention: return "policies";default:return "configuration" } }
    var id: String { rawValue }
    var title: String { switch self { case .importStage:return "Importar unidades para revisión";case .importApply:return "Aplicar importación revisada";case .importReject:return "Rechazar importación"; case .packagingLevel:return "Empaque de producto";case .scopedSequence:return "Numeración por ámbito";case .scopedField:return "Campo con permiso de consulta";case .tagDefinition:return "Etiqueta"; case .jobSchedule:return "Programar revisión de configuración";case .jobExecute:return "Ejecutar revisión pendiente";case .jobCancel:return "Cancelar tareas pendientes del plan";case .eventConsume:return "Procesar resultado de revisión";case .eventReplayExecute:return "Ejecutar replay aprobado"; case .evidencePolicy:return "Política de notas y evidencia";case .evidenceNoteAdd:return "Añadir nota de revisión";case .evidenceNoteEdit:return "Corregir nota conservando historial";case .evidenceAttachment:return "Vincular evidencia validada"; case .archivePolicy:return "Política de archivo";case .configurationArchive:return "Archivar una copia de configuración";case .legalHoldPlace:return "Establecer retención legal";case .legalHoldRelease:return "Liberar retención legal";case .archiveRestore:return "Recuperar copia archivada"; case .workflowApprover:return "Asignar aprobador";case .workflowApproverRevoke:return "Revocar aprobador";case .workflowDelegate:return "Delegar aprobación";case .workflowDelegateRevoke:return "Revocar delegación";case .workflowEscalate:return "Escalar aprobación pendiente"; case .jobRetry:return "Reintentar una tarea";case .eventReplay:return "Preparar replay de eventos"; case .unit: return "Unidad"; case .conversion: return "Conversión"; case .sequence: return "Numeración operativa"; case .field: return "Campo personalizado";case .workflow:return "Política de aprobación";case .lifecycle:return "Política de estados";case .calendar:return "Calendario laboral";case .retention:return "Política de conservación";case .capabilityState:return "Estado de una capacidad";case .capabilityDependency:return "Dependencia de una capacidad" } }
    var owner: String { switch self { case .importStage,.importApply,.importReject:return "foundation.data_quality"; case .packagingLevel:return "foundation.quantity";case .scopedSequence:return "integration";case .scopedField,.tagDefinition:return "foundation.custom_fields"; case .jobSchedule,.jobExecute,.jobCancel:return "foundation.scheduler";case .eventConsume,.eventReplayExecute:return "integration"; case .evidencePolicy,.evidenceNoteAdd,.evidenceNoteEdit,.evidenceAttachment:return "foundation.evidence"; case .archivePolicy,.configurationArchive,.legalHoldPlace,.legalHoldRelease,.archiveRestore:return "foundation.retention"; case .workflowApprover,.workflowApproverRevoke,.workflowDelegate,.workflowDelegateRevoke,.workflowEscalate:return "foundation.workflow"; case .jobRetry:return "foundation.scheduler";case .eventReplay:return "integration"; case .unit, .conversion: return "foundation.quantity"; case .sequence: return "integration"; case .field: return "foundation.custom_fields";case .workflow:return "foundation.workflow";case .lifecycle:return "foundation.lifecycle";case .calendar:return "foundation.scheduler";case .retention:return "foundation.retention";case .capabilityState,.capabilityDependency:return "platform.capability_graph" } }
    var defaults: [String:String] { switch self {
        case .importStage:return ["sourceName":"","locale":"","timeZone":"","sourceJson":""]
        case .importApply,.importReject:return ["batchId":"","duplicatePolicy":"REQUIRE_REVIEW"]
        case .packagingLevel:return ["productId":"","packagingUnitId":"","containedUnitId":"","containedQuantity":"1","barcode":""]
        case .scopedSequence:return ["scopeType":"ORGANIZATION","scopeId":"","ownerType":"PURCHASE_ORDER","period":"NONE","prefix":"PO","padding":"6","initialValue":"1"]
        case .scopedField:return ["ownerType":"PRODUCT","valueType":"text","required":"false","indexPolicy":"NONE","permissionScope":"business.catalog.view","enumValues":""]
        case .tagDefinition:return ["displayName":"","ownerTypes":"PRODUCT"]
        case .jobSchedule:return ["sourceSnapshotId":"","calendarId":"","localDate":"","localTime":"09:00","recurrence":"ONCE","occurrenceLimit":"1","maxAttempts":"3"]
        case .jobExecute:return ["jobVersion":"1"]
        case .jobCancel:return ["scheduleVersion":"1"]
        case .eventConsume,.eventReplayExecute:return ["itemCount":"1"]
        case .evidencePolicy:return ["allowNotes":"true","allowAttachments":"true","maxNoteCharacters":"2000","maxAttachmentBytes":"1048576","allowedMediaTypes":"application/pdf,text/plain"]
        case .evidenceNoteAdd:return ["body":"","sourceVersion":"1"]
        case .evidenceNoteEdit:return ["body":"","commentVersion":"1","sourceId":""]
        case .evidenceAttachment:return ["evidenceRefId":"","sourceVersion":"1"]
        case .archivePolicy:return ["retentionPolicyId":"","archiveAfterDays":"0","restoreSlaHours":"24"]
        case .configurationArchive:return ["archivePolicyId":""]
        case .legalHoldPlace,.legalHoldRelease,.archiveRestore:return [:]
        case .workflowApprover,.workflowDelegate,.workflowEscalate:return ["actorId":""]
        case .workflowApproverRevoke,.workflowDelegateRevoke:return [:]
        case .jobRetry:return ["jobVersion":"1"]
        case .eventReplay:return ["fromSequence":"1","toSequence":"1"]
        case .unit: return ["category":"COUNT","decimalScale":"0","rounding":"HALF_UP","symbol":"u"]
        case .conversion: return ["fromCode":"","toCode":"","factor":"1"]
        case .sequence: return ["initialValue":"1"]
        case .field: return ["ownerType":"PURCHASE_ORDER","valueType":"text","required":"false","indexPolicy":"NONE"]
        case .workflow:return ["ownerDomain":"procurement","requiredScope":"foundations.configuration.manage","completionPolicy":"ANY","separation":"true"]
        case .lifecycle:return ["ownerDomain":"inventory","aggregateType":"RESERVATION","requiredScope":"foundations.configuration.manage","transition":"RELEASE"]
        case .calendar:return ["timeZoneId":"UTC","workingDays":"1,2,3,4,5","cutOffTime":"18:00"]
        case .capabilityState:return ["requestedStatus":"READY"]
        case .capabilityDependency:return ["requiredCapabilityCode":"","requiredStatus":"ACTIVE"]
        case .retention:return ["jurisdictionPack":"","retentionDays":"365","replayHorizonDays":"30","immutableHistory":"true","purgeAllowed":"false"]
    } }
}
struct AdminConfigurationProposal: Codable, Equatable, Sendable {
    var kind: AdminConfigurationKind
    var code: String
    var expectedVersion: Int
    var reason: String
    var validFrom: String
    var validUntil: String
    var values: [String:String]
    static let sequenceOwners=["QUOTATION","SALES_ORDER","PURCHASE_ORDER","RECEIPT","STOCK_MOVEMENT","PAYROLL_RUN","PRODUCTION_ORDER","SHIPMENT","IMPORT_BATCH","SERVICE_ORDER"]
    static let fieldPermissions=["PRODUCT":"business.catalog.view","CUSTOMER":"business.customers.view","SUPPLIER":"suppliers.view","PURCHASE_ORDER":"purchase_orders.view","SALES_ORDER":"business.sales.view"]
    static let fieldTypes=["text","long_text","integer","exact_decimal","boolean","date","instant","enum","party_reference","product_reference","document_reference"]
    static func lowerUUID(_ value:String)->Bool { value.range(of:"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$",options:.regularExpression) != nil }
    var definitionReference:String {
        if kind == .scopedSequence { return kind.rawValue+":"+["scopeType","scopeId","ownerType","period"].map({values[$0] ?? ""}).joined(separator:":")+":"+code }
        return kind.rawValue+":"+(kind == .scopedField ? (values["ownerType"] ?? "")+":" : "")+code
    }
    func validate() throws {
        guard code.range(of:(kind == .jobRetry || kind.isWorkflowControl || kind.archiveImmediate || kind.evidenceImmediate || (kind.isExecution && kind != .jobSchedule)) ? "^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$" : kind == .jobSchedule ? "^[A-Z][A-Z0-9_]{2,47}$" : kind == .eventReplay ? "^[a-z][a-z0-9_.:-]{2,191}$" : kind.isCapability ? "^[A-Za-z][A-Za-z0-9_.-]{0,79}$" : "^[A-Z][A-Z0-9_]{0,31}$", options:.regularExpression) != nil,
              (0...999999999).contains(expectedVersion), (8...500).contains(reason.trimmingCharacters(in:.whitespacesAndNewlines).count),
              Set(values.keys) == Set(kind.defaults.keys), values.allSatisfy({ pair in (!pair.value.isEmpty || (kind == .packagingLevel && pair.key == "barcode") || (kind == .scopedSequence && pair.key == "scopeId") || (kind == .scopedField && pair.key == "enumValues")) && pair.value.utf8.count <= (kind.isImport ? 32768 : kind.isEvidence ? 2000 : kind.isDefinition ? 1200 : 160) }),
              Self.date(validFrom) != nil,
              ((kind == .sequence || kind == .scopedSequence || kind.isCapability || kind.isRecovery || kind.workflowImmediate || kind.archiveImmediate || kind.evidenceImmediate || kind.isExecution) ? validUntil.isEmpty : (Self.date(validUntil).map { $0 > Self.date(validFrom)! } ?? false))
        else { throw AdminFoundationControlError.invalidResponse }
        if kind == .conversion { guard code == (values["fromCode"] ?? "") + "_TO_" + (values["toCode"] ?? "") else { throw AdminFoundationControlError.invalidResponse } }
        try validatePolicyValues()
    }
    private func validatePolicyValues() throws {
        let domains=["commerce","procurement","inventory","finance","hr","production","logistics"]
        switch kind {
        case .importStage:
            guard expectedVersion==0,let name=values["sourceName"],name.range(of:"^[A-Za-z0-9][A-Za-z0-9._ -]{0,79}$",options:.regularExpression) != nil,
                let locale=values["locale"],locale.range(of:"^[a-z]{2,3}-[A-Z]{2}$",options:.regularExpression) != nil,
                TimeZone(identifier:values["timeZone"] ?? "") != nil,
                let bytes=values["sourceJson"]?.data(using:.utf8),bytes.count<=32768,
                let document=(try? JSONSerialization.jsonObject(with:bytes)) as? [String:Any],
                Set(document.keys)==Set(["schemaVersion","rows"]),document["schemaVersion"] as? Int == 1,
                let rows=document["rows"] as? [Any],(1...50).contains(rows.count)
            else { throw AdminFoundationControlError.invalidResponse }
        case .importApply,.importReject:
            guard expectedVersion==0,Self.lowerUUID(values["batchId"] ?? ""),["REQUIRE_REVIEW","LINK_IDENTICAL"].contains(values["duplicatePolicy"] ?? "") else { throw AdminFoundationControlError.invalidResponse }
        case .packagingLevel:
            guard ["productId","packagingUnitId","containedUnitId"].allSatisfy({ Self.lowerUUID(values[$0] ?? "") }),values["packagingUnitId"] != values["containedUnitId"],
                let quantity=values["containedQuantity"],quantity.range(of:"^[0-9]{1,18}([.][0-9]{1,12})?$",options:.regularExpression) != nil,
                let number=Decimal(string:quantity,locale:Locale(identifier:"en_US_POSIX")),number>0,
                values["barcode"] == "" || values["barcode"]?.range(of:"^[0-9]{8,14}$",options:.regularExpression) != nil else { throw AdminFoundationControlError.invalidResponse }
        case .scopedSequence:
            guard let scope=values["scopeType"],["ORGANIZATION","LEGAL_ENTITY","BRANCH"].contains(scope),
                (scope == "ORGANIZATION" ? values["scopeId"] == "" : Self.lowerUUID(values["scopeId"] ?? "")),
                Self.sequenceOwners.contains(values["ownerType"] ?? ""),
                values["period"] == "NONE" || values["period"]?.range(of:"^[2-9][0-9]{3}$",options:.regularExpression) != nil,
                let prefix=values["prefix"],prefix.range(of:"^[A-Z][A-Z0-9-]{0,15}$",options:.regularExpression) != nil,
                (code+" "+prefix).range(of:"FISCAL|SRI|INVOICE|TAX|FACTURA",options:.regularExpression)==nil,
                let padding=Int(values["padding"] ?? ""),(1...18).contains(padding),String(padding)==values["padding"],
                let initial=Int64(values["initialValue"] ?? ""),initial>0,initial<=999999999999999999,String(initial)==values["initialValue"],expectedVersion==0 else { throw AdminFoundationControlError.invalidResponse }
        case .scopedField:
            guard let owner=values["ownerType"],let permission=Self.fieldPermissions[owner],
                let valueType=values["valueType"],Self.fieldTypes.contains(valueType),
                ["true","false"].contains(values["required"] ?? ""),["NONE","EXACT","RANGE"].contains(values["indexPolicy"] ?? ""),
                [permission,"foundations.configuration.manage"].contains(values["permissionScope"] ?? ""),
                (values["indexPolicy"] != "RANGE" || ["integer","exact_decimal","date","instant"].contains(valueType)),
                (valueType != "long_text" || values["indexPolicy"] == "NONE"),
                code.range(of:"TAX|FISCAL|PRICE|PERMISSION|BALANCE|STOCK|ACCOUNT|PAYROLL|SALARY",options:.regularExpression)==nil else { throw AdminFoundationControlError.invalidResponse }
            let choices=(values["enumValues"] ?? "").components(separatedBy:"|")
            if valueType == "enum" {
                guard (1...32).contains(choices.count),Set(choices).count==choices.count,choices.allSatisfy({$0.range(of:"^[A-Z][A-Z0-9_]{0,31}$",options:.regularExpression) != nil}) else { throw AdminFoundationControlError.invalidResponse }
            } else if values["enumValues"] != "" { throw AdminFoundationControlError.invalidResponse }
        case .tagDefinition:
            let owners=(values["ownerTypes"] ?? "").components(separatedBy:"|")
            guard let name=values["displayName"],!name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,name.count<=80,
                (1...5).contains(owners.count),Set(owners).count==owners.count,owners.allSatisfy({Self.fieldPermissions[$0] != nil}) else { throw AdminFoundationControlError.invalidResponse }
        case .jobSchedule:
            guard ["sourceSnapshotId","calendarId"].allSatisfy({ (values[$0] ?? "").range(of:"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$",options:.regularExpression) != nil }),
                (values["localDate"] ?? "").range(of:"^\\d{4}-\\d{2}-\\d{2}$",options:.regularExpression) != nil,
                (values["localTime"] ?? "").range(of:"^([01][0-9]|2[0-3]):[0-5][0-9]$",options:.regularExpression) != nil,
                ["ONCE","WORKING_DAILY"].contains(values["recurrence"] ?? ""),let count=Int(values["occurrenceLimit"] ?? ""),(1...31).contains(count),String(count)==values["occurrenceLimit"],
                (values["recurrence"] != "ONCE" || count==1),let attempts=Int(values["maxAttempts"] ?? ""),(1...5).contains(attempts),String(attempts)==values["maxAttempts"] else { throw AdminFoundationControlError.invalidResponse }
        case .jobExecute,.jobCancel,.eventConsume,.eventReplayExecute:
            let key=kind == .jobExecute ? "jobVersion" : kind == .jobCancel ? "scheduleVersion" : "itemCount"
            let limit=kind == .eventConsume ? 1 : kind == .eventReplayExecute ? 100 : 999999999
            guard let number=Int(values[key] ?? ""),(1...limit).contains(number),String(number)==values[key] else { throw AdminFoundationControlError.invalidResponse }
        case .evidencePolicy:
            let media=(values["allowedMediaTypes"] ?? "").components(separatedBy:",")
            let allowed=Set(["application/json","application/pdf","application/xml","image/jpeg","image/png","text/csv","text/plain","text/xml"])
            guard code=="ADMIN_CONFIGURATION",["true","false"].contains(values["allowNotes"] ?? ""),["true","false"].contains(values["allowAttachments"] ?? ""),
                let count=Int(values["maxNoteCharacters"] ?? ""),(1...2000).contains(count),String(count)==values["maxNoteCharacters"],
                let bytes=Int(values["maxAttachmentBytes"] ?? ""),(1...104857600).contains(bytes),String(bytes)==values["maxAttachmentBytes"],
                (1...8).contains(media.count),media==Array(Set(media)).sorted(),Set(media).isSubset(of:allowed) else { throw AdminFoundationControlError.invalidResponse }
        case .evidenceNoteAdd,.evidenceNoteEdit,.evidenceAttachment:
            let key=kind == .evidenceNoteEdit ? "commentVersion" : "sourceVersion"
            guard let version=Int(values[key] ?? ""),(1...999999999).contains(version),String(version)==values[key] else { throw AdminFoundationControlError.invalidResponse }
            if kind == .evidenceNoteEdit || kind == .evidenceAttachment {
                let idKey=kind == .evidenceNoteEdit ? "sourceId" : "evidenceRefId"
                guard (values[idKey] ?? "").range(of:"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$",options:.regularExpression) != nil else { throw AdminFoundationControlError.invalidResponse }
            }
            if kind != .evidenceAttachment {
                guard let body=values["body"],!body.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
                    body.range(of:"(-----BEGIN[\\s].*PRIVATE KEY|Bearer[\\s]+[A-Za-z0-9._-]{16,}|gh[pousr]_[A-Za-z0-9]{30,}|AKIA[A-Z0-9]{16})",options:[.regularExpression,.caseInsensitive])==nil else { throw AdminFoundationControlError.invalidResponse }
            }
        case .archivePolicy:
            guard UUID(uuidString:values["retentionPolicyId"] ?? "") != nil,
                let days=Int(values["archiveAfterDays"] ?? ""),(0...999999).contains(days),String(days)==values["archiveAfterDays"],
                let hours=Int(values["restoreSlaHours"] ?? ""),(1...720).contains(hours),String(hours)==values["restoreSlaHours"] else { throw AdminFoundationControlError.invalidResponse }
        case .configurationArchive:
            guard UUID(uuidString:values["archivePolicyId"] ?? "") != nil else { throw AdminFoundationControlError.invalidResponse }
        case .legalHoldPlace,.legalHoldRelease,.archiveRestore:break
        case .workflowApprover,.workflowDelegate,.workflowEscalate:
            guard let actor=values["actorId"],actor.range(of:"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$",options:.regularExpression) != nil else { throw AdminFoundationControlError.invalidResponse }
            if !kind.workflowImmediate {
                guard let start=Self.date(validFrom),let end=Self.date(validUntil),end.timeIntervalSince(start)<=90*86400 else { throw AdminFoundationControlError.invalidResponse }
            }
        case .jobRetry:
            guard let version=Int(values["jobVersion"] ?? ""),(1...999999999).contains(version),String(version)==values["jobVersion"] else { throw AdminFoundationControlError.invalidResponse }
        case .eventReplay:
            guard let first=Int64(values["fromSequence"] ?? ""),let last=Int64(values["toSequence"] ?? ""),
                first>0,last>=first,last<=999999999999999999,last-first<1000,
                String(first)==values["fromSequence"],String(last)==values["toSequence"] else { throw AdminFoundationControlError.invalidResponse }
        case .capabilityState:
            guard ["READY","ACTIVE","INACTIVE"].contains(values["requestedStatus"] ?? "") else { throw AdminFoundationControlError.invalidResponse }
        case .capabilityDependency:
            guard ["READY","ACTIVE"].contains(values["requiredStatus"] ?? ""),
                let required=values["requiredCapabilityCode"],required != code,
                required.range(of:"^[A-Za-z][A-Za-z0-9_.-]{0,79}$",options:.regularExpression) != nil else { throw AdminFoundationControlError.invalidResponse }
        case .workflow:
            guard domains.contains(values["ownerDomain"] ?? ""),values["completionPolicy"]=="ANY",values["separation"]=="true" else { throw AdminFoundationControlError.invalidResponse }
        case .lifecycle:
            let aggregate=values["aggregateType"],transition=values["transition"]
            guard domains.contains(values["ownerDomain"] ?? ""),
                (aggregate=="RESERVATION" && ["RELEASE","EXPIRE"].contains(transition ?? "")) ||
                (aggregate=="COMMITMENT" && ["RELEASE","CANCEL"].contains(transition ?? "")) else { throw AdminFoundationControlError.invalidResponse }
        case .calendar:
            let zone=values["timeZoneId"] ?? "",days=values["workingDays"] ?? "",cutoff=values["cutOffTime"] ?? ""
            let dayList=days.split(separator:",").map { String($0) }
            guard TimeZone(identifier:zone) != nil,(zone=="UTC" || zone.contains("/")),
                days.range(of:"^[1-7](,[1-7]){0,6}$",options:.regularExpression) != nil,
                dayList==Array(Set(dayList)).sorted(),
                cutoff.range(of:"^([01][0-9]|2[0-3]):[0-5][0-9]$",options:.regularExpression) != nil else { throw AdminFoundationControlError.invalidResponse }
        case .retention:
            guard let retention=Int(values["retentionDays"] ?? ""),let replay=Int(values["replayHorizonDays"] ?? ""),
                (0...999999).contains(retention),(0...retention).contains(replay),
                values["immutableHistory"]=="true",values["purgeAllowed"]=="false",
                (values["jurisdictionPack"] ?? "").range(of:"^[A-Z][A-Z0-9_.-]{1,79}$",options:.regularExpression) != nil else { throw AdminFoundationControlError.invalidResponse }
        default:break
        }
    }
    static func date(_ value: String) -> Date? {
        let parser = ISO8601DateFormatter(); parser.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        if let date = parser.date(from:value) { return date }
        parser.formatOptions = [.withInternetDateTime]; return parser.date(from:value)
    }
}
struct AdminCapabilityCandidateControl:Codable,Equatable,Sendable {
    let capabilityId:UUID
    let currentStatus:String
    let requestedStatus:String?
    let requiredCapabilityId:UUID?
    let graphHash:String
    func validate(proposal:AdminConfigurationProposal) throws {
        guard ["DRAFT","READY","ACTIVE","INACTIVE","BLOCKED"].contains(currentStatus),
            graphHash.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil else { throw AdminFoundationControlError.invalidResponse }
        if proposal.kind == .capabilityState {
            guard requestedStatus==proposal.values["requestedStatus"],requestedStatus != currentStatus,requiredCapabilityId == nil else { throw AdminFoundationControlError.invalidResponse }
        } else {
            guard requestedStatus == nil,let requiredCapabilityId,requiredCapabilityId != capabilityId,currentStatus != "ACTIVE" else { throw AdminFoundationControlError.invalidResponse }
        }
    }
}
struct AdminRecoveryCandidateControl:Codable,Equatable,Sendable {
    let resourceId:UUID
    let resourceVersion:Int
    let currentStatus:String
    let resultingStatus:String
    let itemCount:Int
    let sourceHash:String
    func validate(proposal:AdminConfigurationProposal) throws {
        guard sourceHash.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil,resourceVersion>=0 else { throw AdminFoundationControlError.invalidResponse }
        if proposal.kind == .jobRetry {
            guard resourceId==UUID(uuidString:proposal.code),resourceVersion==Int(proposal.values["jobVersion"] ?? ""),
                ["RETRY","DEAD_LETTER"].contains(currentStatus),resultingStatus=="READY",itemCount==1 else { throw AdminFoundationControlError.invalidResponse }
        } else {
            guard currentStatus=="ACTIVE",resultingStatus=="MATERIALIZED",(1...1000).contains(itemCount) else { throw AdminFoundationControlError.invalidResponse }
        }
    }
}
struct AdminWorkflowCandidateControl:Codable,Equatable,Sendable {
    let resourceId:UUID
    let actorId:UUID
    let scope:String
    let currentStatus:String
    let resultingStatus:String
    let sourceHash:String
    func validate(proposal:AdminConfigurationProposal) throws {
        let states:[AdminConfigurationKind:[String]]=[.workflowApprover:["UNASSIGNED","ASSIGNED"],.workflowApproverRevoke:["ASSIGNED","REVOKED"],.workflowDelegate:["UNASSIGNED","DELEGATED"],.workflowDelegateRevoke:["DELEGATED","REVOKED"],.workflowEscalate:["PENDING","ESCALATED"]]
        guard resourceId==UUID(uuidString:proposal.code),!scope.isEmpty,scope.count<=160,
            sourceHash.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil,
            states[proposal.kind]==[currentStatus,resultingStatus],
            proposal.values["actorId"]==nil || actorId==UUID(uuidString:proposal.values["actorId"]!) else { throw AdminFoundationControlError.invalidResponse }
    }
}
struct AdminConfigurationResolved:Codable,Equatable,Sendable {
    let fromStatus:String?
    let toStatus:String?
    func validateLifecycle(values:[String:String]) throws {
        let expectedFrom=values["aggregateType"]=="RESERVATION" ? "HELD" : "ACTIVE"
        let expectedTo=["RELEASE":"RELEASED","EXPIRE":"EXPIRED","CANCEL":"CANCELLED"][values["transition"] ?? ""]
        guard fromStatus==expectedFrom,let expectedTo,toStatus==expectedTo else { throw AdminFoundationControlError.invalidResponse }
    }
}
struct AdminArchiveCandidateControl:Codable,Equatable,Sendable {
    let resourceId:UUID
    let sourceId:UUID
    let sourceVersion:Int
    let manifestId:UUID?
    let policyId:UUID?
    let currentStatus:String
    let resultingStatus:String
    let itemCount:Int
    let byteCount:Int
    let contentHash:String?
    let copyOnly:Bool
    let sourceHash:String
    func validate(proposal:AdminConfigurationProposal) throws {
        guard copyOnly,sourceVersion>0,sourceHash.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil else { throw AdminFoundationControlError.invalidResponse }
        if proposal.kind == .archivePolicy {
            guard resourceId==UUID(uuidString:proposal.values["retentionPolicyId"] ?? ""),sourceId==resourceId,
                manifestId==nil,policyId==nil,itemCount==0,byteCount==0,contentHash==nil,
                ["NEW","ACTIVE"].contains(currentStatus),resultingStatus=="ACTIVE" else { throw AdminFoundationControlError.invalidResponse }
        } else {
            guard resourceId==UUID(uuidString:proposal.code),policyId != nil,itemCount==1,(1...1048576).contains(byteCount),
                contentHash?.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil else { throw AdminFoundationControlError.invalidResponse }
            switch proposal.kind {
            case .configurationArchive:
                guard sourceId==resourceId,manifestId==nil,policyId==UUID(uuidString:proposal.values["archivePolicyId"] ?? ""),currentStatus=="LIVE",resultingStatus=="SEALED" else { throw AdminFoundationControlError.invalidResponse }
            case .legalHoldPlace:
                guard manifestId==resourceId,currentStatus=="UNHELD",resultingStatus=="ACTIVE" else { throw AdminFoundationControlError.invalidResponse }
            case .legalHoldRelease:
                guard manifestId != nil,currentStatus=="ACTIVE",resultingStatus=="RELEASED" else { throw AdminFoundationControlError.invalidResponse }
            case .archiveRestore:
                guard manifestId==resourceId,currentStatus=="SEALED",resultingStatus=="RESTORED" else { throw AdminFoundationControlError.invalidResponse }
            default:throw AdminFoundationControlError.invalidResponse
            }
        }
    }
}
struct AdminArchiveExport:Codable,Equatable,Sendable {
    let schemaVersion:Int
    let organizationId:String
    let restoreId:UUID
    let manifestId:UUID
    let sourceId:UUID
    let sourceVersion:Int
    let checksum:String
    let byteCount:Int
    let itemCount:Int
    let copyOnly:Bool
    let content:String
    func validatedData(organization:String,restore:UUID,expectedSource:UUID,expectedVersion:Int,expectedManifest:UUID,expectedHash:String) throws -> Data {
        let bytes=Data(content.utf8)
        guard schemaVersion==1,organizationId==organization,restoreId==restore,sourceId==expectedSource,sourceVersion==expectedVersion,sourceVersion>0,manifestId==expectedManifest,
            copyOnly,itemCount==1,(1...1048576).contains(byteCount),bytes.count==byteCount,checksum==expectedHash,
            SHA256.hash(data:bytes).map({ String(format:"%02x",$0) }).joined()==checksum,
            let json=try JSONSerialization.jsonObject(with:bytes) as? [String:Any],json["schemaVersion"] as? Int==1,
            json["organizationId"] as? String==organization,let source=json["source"] as? [String:Any],
            source["id"] as? String==sourceId.uuidString.lowercased(),source["snapshot_version"] as? Int==sourceVersion
        else { throw AdminFoundationControlError.invalidResponse }
        return bytes
    }
}

struct AdminEvidenceCandidateControl:Codable,Equatable,Sendable {
    var sourceId:UUID?
    var sourceVersion:Int?
    var threadId:UUID?
    var policyId:UUID?
    var policyVersion:Int?
    var commentId:UUID?
    var evidenceRefId:UUID?
    var contentHash:String?
    var resultVersion:Int
    var historyPreserved:Bool
    var sourceHash:String
    func validate(proposal:AdminConfigurationProposal) throws {
        guard historyPreserved,resultVersion>0,sourceHash.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil else { throw AdminFoundationControlError.invalidResponse }
        if proposal.kind == .evidencePolicy {
            guard sourceId==nil,sourceVersion==nil,threadId==nil,policyId==nil,policyVersion==nil,commentId==nil,evidenceRefId==nil,contentHash==nil,
                resultVersion==proposal.expectedVersion+1 else { throw AdminFoundationControlError.invalidResponse }
        } else {
            guard sourceId != nil,(sourceVersion ?? 0)>0,threadId != nil,policyId != nil,(policyVersion ?? 0)>0,
                contentHash?.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil else { throw AdminFoundationControlError.invalidResponse }
            if proposal.kind == .evidenceNoteEdit {
                guard commentId==UUID(uuidString:proposal.code),sourceId==UUID(uuidString:proposal.values["sourceId"] ?? ""),
                    resultVersion==(Int(proposal.values["commentVersion"] ?? "") ?? 0)+1 else { throw AdminFoundationControlError.invalidResponse }
            } else {
                guard sourceId==UUID(uuidString:proposal.code),sourceVersion==Int(proposal.values["sourceVersion"] ?? ""),commentId==nil,resultVersion==1 else { throw AdminFoundationControlError.invalidResponse }
            }
            if proposal.kind == .evidenceAttachment {
                guard evidenceRefId==UUID(uuidString:proposal.values["evidenceRefId"] ?? "") else { throw AdminFoundationControlError.invalidResponse }
            } else {
                guard evidenceRefId==nil,contentHash==SHA256.hash(data:Data((proposal.values["body"] ?? "").utf8)).map({String(format:"%02x",$0)}).joined() else { throw AdminFoundationControlError.invalidResponse }
            }
        }
    }
}

struct AdminExecutionOccurrence:Codable,Equatable,Sendable {
    var ordinal:Int
    var localDate:String
    var scheduledAt:String
}
struct AdminExecutionJob:Codable,Equatable,Sendable {
    var id:UUID
    var ordinal:Int
    var scheduledAt:String
}
struct AdminExecutionCandidateControl:Codable,Equatable,Sendable {
    var resourceId:UUID?
    var sourceId:UUID?
    var sourceHash:String?
    var itemCount:Int
    var occurrences:[AdminExecutionOccurrence]
    var resultingStatus:String
    var adapter:String
    var stateHash:String
    var historyPreserved:Bool
    var duplicateEffects:Int
    func validate(proposal:AdminConfigurationProposal) throws {
        let states:[AdminConfigurationKind:String]=[.jobSchedule:"READY",.jobExecute:"COMPLETED",.jobCancel:"CANCELLED",.eventConsume:"DELIVERED",.eventReplayExecute:"COMPLETED"]
        guard adapter=="administration.configuration.integrity.v1",historyPreserved,duplicateEffects==0,
            stateHash.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil,
            resultingStatus==states[proposal.kind],(1...100).contains(itemCount) else { throw AdminFoundationControlError.invalidResponse }
        if [.jobSchedule,.jobExecute,.jobCancel].contains(proposal.kind) {
            guard sourceId != nil,sourceHash?.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil else { throw AdminFoundationControlError.invalidResponse }
        } else { guard sourceId==nil,sourceHash==nil else { throw AdminFoundationControlError.invalidResponse } }
        if proposal.kind == .jobSchedule {
            guard resourceId==nil,sourceId==UUID(uuidString:proposal.values["sourceSnapshotId"] ?? ""),itemCount==Int(proposal.values["occurrenceLimit"] ?? ""),occurrences.count==itemCount,
                occurrences.map(\.ordinal)==Array(1...itemCount),Set(occurrences.map(\.localDate)).count==itemCount else { throw AdminFoundationControlError.invalidResponse }
            var previous:Date?=nil
            for occurrence in occurrences {
                guard occurrence.localDate.range(of:"^\\d{4}-\\d{2}-\\d{2}$",options:.regularExpression) != nil,let instant=AdminConfigurationProposal.date(occurrence.scheduledAt),previous.map({instant>$0}) ?? true else { throw AdminFoundationControlError.invalidResponse }
                previous=instant
            }
        } else {
            guard resourceId==UUID(uuidString:proposal.code),occurrences.isEmpty else { throw AdminFoundationControlError.invalidResponse }
            if proposal.kind == .jobExecute || proposal.kind == .eventConsume { guard itemCount==1 else { throw AdminFoundationControlError.invalidResponse } }
            if proposal.kind == .eventReplayExecute { guard itemCount==Int(proposal.values["itemCount"] ?? "") else { throw AdminFoundationControlError.invalidResponse } }
        }
    }
}
struct AdminExecutionResult:Codable,Equatable,Sendable {
    var status:String
    var itemCount:Int
    var scheduleId:UUID?
    var jobs:[AdminExecutionJob]?
    var executionId:UUID?
    var eventId:UUID?
    var resultId:UUID?
    var resultHash:String?
    var appliedCount:Int?
    var skippedCount:Int?
    func validate(control:AdminExecutionCandidateControl,kind:AdminConfigurationKind,target:UUID?) throws {
        guard status==control.resultingStatus,itemCount==control.itemCount,target != nil else { throw AdminFoundationControlError.invalidResponse }
        switch kind {
        case .jobSchedule:
            guard scheduleId==target,let jobs,jobs.count==itemCount,Set(jobs.map(\.id)).count==itemCount,
                jobs.map(\.ordinal)==control.occurrences.map(\.ordinal),jobs.map({AdminConfigurationProposal.date($0.scheduledAt)})==control.occurrences.map({AdminConfigurationProposal.date($0.scheduledAt)}),executionId==nil,eventId==nil,resultId==nil,resultHash==nil,appliedCount==nil,skippedCount==nil else { throw AdminFoundationControlError.invalidResponse }
        case .jobExecute:
            guard target==control.resourceId,executionId != nil,eventId != nil,resultId != nil,Set([target,executionId,eventId,resultId].compactMap({$0})).count==4,
                resultHash?.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil,
                scheduleId==nil,jobs==nil,appliedCount==nil,skippedCount==nil else { throw AdminFoundationControlError.invalidResponse }
        case .eventConsume:
            guard target==control.resourceId,eventId != nil,resultHash?.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil,
                scheduleId==nil,jobs==nil,executionId==nil,resultId==nil,appliedCount==nil,skippedCount==nil else { throw AdminFoundationControlError.invalidResponse }
        case .eventReplayExecute:
            guard target==control.resourceId,let appliedCount,let skippedCount,appliedCount>=0,skippedCount>=0,appliedCount+skippedCount==itemCount,
                scheduleId==nil,jobs==nil,executionId==nil,eventId==nil,resultId==nil,resultHash==nil else { throw AdminFoundationControlError.invalidResponse }
        case .jobCancel:
            guard target==control.resourceId,scheduleId==nil,jobs==nil,executionId==nil,eventId==nil,resultId==nil,resultHash==nil,appliedCount==nil,skippedCount==nil else { throw AdminFoundationControlError.invalidResponse }
        default:throw AdminFoundationControlError.invalidResponse
        }
    }
}

struct AdminDefinitionControl:Codable,Equatable,Sendable {
    var sourceHash:String
    var historyPreserved:Bool
    var productId:UUID? = nil
    var packagingUnitId:UUID? = nil
    var containedUnitId:UUID? = nil
    var scopeId:UUID? = nil
    var sequenceName:String? = nil
    var permissionScope:String? = nil
    var enumValues:[String]? = nil
    func validate(proposal:AdminConfigurationProposal) throws {
        guard sourceHash.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil,historyPreserved else { throw AdminFoundationControlError.invalidResponse }
        let v=proposal.values
        if proposal.kind == .packagingLevel {
            guard productId==UUID(uuidString:v["productId"] ?? ""),packagingUnitId==UUID(uuidString:v["packagingUnitId"] ?? ""),containedUnitId==UUID(uuidString:v["containedUnitId"] ?? ""),productId != nil,packagingUnitId != nil,containedUnitId != nil else { throw AdminFoundationControlError.invalidResponse }
        } else if productId != nil || packagingUnitId != nil || containedUnitId != nil { throw AdminFoundationControlError.invalidResponse }
        if proposal.kind == .scopedSequence {
            guard scopeId != nil,(v["scopeType"] == "ORGANIZATION" || scopeId==UUID(uuidString:v["scopeId"] ?? "")),sequenceName?.range(of:"^admin[.]scoped[.][0-9a-f]{64}$",options:.regularExpression) != nil else { throw AdminFoundationControlError.invalidResponse }
        } else if scopeId != nil || sequenceName != nil { throw AdminFoundationControlError.invalidResponse }
        if proposal.kind == .scopedField {
            guard permissionScope==v["permissionScope"],enumValues==(v["valueType"] == "enum" ? v["enumValues"]?.components(separatedBy:"|") : nil) else { throw AdminFoundationControlError.invalidResponse }
        } else if permissionScope != nil || enumValues != nil { throw AdminFoundationControlError.invalidResponse }
    }
}

struct AdminImportRow: Codable,Equatable,Sendable,Identifiable {
    let rowNumber:Int
    let sourceIdentifier:String
    let code:String
    let decision:String
    let error:String?
    let targetId:UUID?
    var id:Int { rowNumber }
    var summary:String {
        switch decision { case "CREATE":return "Crear unidad";case "LINK_IDENTICAL":return "Vincular con la unidad existente";default:return error ?? "Fila rechazada" }
    }
}
struct AdminImportControl: Codable,Equatable,Sendable {
    let batchId:UUID?
    let fileHash:String
    let duplicatePolicy:String
    let rowCount:Int
    let createCount:Int
    let matchCount:Int
    let errorCount:Int
    let sourceRetained:Bool
    let allOrNothing:Bool
    let canonicalOwner:String
    let masterUpdatesAllowed:Bool
    let rows:[AdminImportRow]
    func validate(proposal:AdminConfigurationProposal) throws {
        guard (1...50).contains(rowCount),rows.count==rowCount,createCount>=0,matchCount>=0,errorCount>=0,
            createCount+matchCount+errorCount==rowCount,sourceRetained,allOrNothing,!masterUpdatesAllowed,canonicalOwner=="foundation.quantity",
            fileHash.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil,
            rows.map(\.rowNumber)==Array(1...rowCount),
            rows.filter({$0.decision=="CREATE"}).count==createCount,
            rows.filter({$0.decision=="LINK_IDENTICAL"}).count==matchCount,
            rows.filter({$0.decision=="REJECT"}).count==errorCount,
            rows.allSatisfy({["CREATE","LINK_IDENTICAL","REJECT"].contains($0.decision) && ($0.decision=="REJECT") == ($0.error != nil) && ($0.decision != "LINK_IDENTICAL" || $0.targetId != nil)})
        else { throw AdminFoundationControlError.invalidResponse }
        if proposal.kind == .importStage {
            let original=Data((proposal.values["sourceJson"] ?? "").utf8)
            guard batchId==nil,duplicatePolicy=="REQUIRE_REVIEW",fileHash==SHA256.hash(data:original).map({String(format:"%02x",$0)}).joined() else { throw AdminFoundationControlError.invalidResponse }
        } else {
            guard batchId==UUID(uuidString:proposal.values["batchId"] ?? ""),batchId != nil,duplicatePolicy==proposal.values["duplicatePolicy"] else { throw AdminFoundationControlError.invalidResponse }
            if proposal.kind == .importApply {
                guard errorCount==0,matchCount==0 || duplicatePolicy=="LINK_IDENTICAL" else { throw AdminFoundationControlError.invalidResponse }
            }
        }
    }
}
struct AdminImportResult: Codable,Equatable,Sendable {
    let batchId:UUID
    let fileHash:String
    let status:String
    let rowCount:Int
    let errorCount:Int
    let canonicalWrites:Int
    let aliasLinks:Int
    let sourceRetained:Bool
    let allOrNothing:Bool
    func validate(control:AdminImportControl,kind:AdminConfigurationKind,target:UUID?) throws {
        let wanted=kind == .importStage ? "REVIEW_REQUIRED" : kind == .importApply ? "APPLIED" : "REJECTED"
        guard batchId==target,(control.batchId==nil || control.batchId==batchId),status==wanted,fileHash==control.fileHash,
            rowCount==control.rowCount,errorCount==control.errorCount,sourceRetained,allOrNothing,
            canonicalWrites==(kind == .importApply ? control.createCount : 0),aliasLinks==(kind == .importApply ? control.matchCount : 0)
        else { throw AdminFoundationControlError.invalidResponse }
    }
}

struct AdminConfigurationCandidate: Codable, Equatable, Sendable {
    let kind: AdminConfigurationKind
    let code: String
    let reference: String
    let owner: String
    let version: Int
    let effectiveFrom: String
    let effectiveUntil: String?
    let values: [String:String]
    var control:AdminCapabilityCandidateControl? = nil
    var recovery:AdminRecoveryCandidateControl? = nil
    var workflow:AdminWorkflowCandidateControl? = nil
    var resolved:AdminConfigurationResolved? = nil
    var archive:AdminArchiveCandidateControl? = nil
    var evidence:AdminEvidenceCandidateControl? = nil
    var execution:AdminExecutionCandidateControl? = nil
    var definition:AdminDefinitionControl? = nil
    var importControl:AdminImportControl? = nil
    func validate(proposal: AdminConfigurationProposal,allowHistoricalLifecycle:Bool=false) throws {
        try proposal.validate()
        if kind.isImport { guard let importControl else { throw AdminFoundationControlError.invalidResponse };try importControl.validate(proposal:proposal) }
        else if importControl != nil { throw AdminFoundationControlError.invalidResponse }
        if kind.isDefinition { guard let definition else { throw AdminFoundationControlError.invalidResponse };try definition.validate(proposal:proposal) }
        else if definition != nil { throw AdminFoundationControlError.invalidResponse }
        if kind.isExecution { guard let execution else { throw AdminFoundationControlError.invalidResponse };try execution.validate(proposal:proposal) }
        else if execution != nil { throw AdminFoundationControlError.invalidResponse }
        if kind.isEvidence { guard let evidence else { throw AdminFoundationControlError.invalidResponse };try evidence.validate(proposal:proposal) }
        else if evidence != nil { throw AdminFoundationControlError.invalidResponse }
        if kind.isArchive { guard let archive else { throw AdminFoundationControlError.invalidResponse };try archive.validate(proposal:proposal) }
        else if archive != nil { throw AdminFoundationControlError.invalidResponse }
        if kind == .lifecycle {
            if let resolved {
                if !(allowHistoricalLifecycle && proposal.values["aggregateType"]=="COMMITMENT" && resolved.fromStatus=="OPEN") {
                    try resolved.validateLifecycle(values:proposal.values)
                } else {
                    guard resolved.toStatus==["RELEASE":"RELEASED","CANCEL":"CANCELLED"][proposal.values["transition"] ?? ""] else { throw AdminFoundationControlError.invalidResponse }
                }
            } else if !allowHistoricalLifecycle { throw AdminFoundationControlError.invalidResponse }
        }
        if kind.isWorkflowControl {
            guard let workflow else { throw AdminFoundationControlError.invalidResponse };try workflow.validate(proposal:proposal)
        } else if workflow != nil { throw AdminFoundationControlError.invalidResponse }
        if kind.isRecovery {
            guard let recovery else { throw AdminFoundationControlError.invalidResponse };try recovery.validate(proposal:proposal)
        } else if recovery != nil { throw AdminFoundationControlError.invalidResponse }
        if kind.isCapability {
            guard let control else { throw AdminFoundationControlError.invalidResponse }
            try control.validate(proposal:proposal)
        } else if control != nil { throw AdminFoundationControlError.invalidResponse }
        guard kind == proposal.kind, code == proposal.code, owner == kind.owner, version == proposal.expectedVersion + 1,
              values == proposal.values, reference == (kind.isDefinition ? proposal.definitionReference : kind.rawValue + ":" + (kind == .field ? (values["ownerType"] ?? "") + ":" : "") + code),
              ((kind.isImport && kind != .importStage) || AdminConfigurationProposal.date(effectiveFrom) == AdminConfigurationProposal.date(proposal.validFrom)),
              ((kind.isImport && kind != .importStage) || effectiveUntil.flatMap(AdminConfigurationProposal.date) == AdminConfigurationProposal.date(proposal.validUntil))
        else { throw AdminFoundationControlError.invalidResponse }
    }
}
struct AdminConfigurationPreview: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let organizationId: String
    let previewId: UUID
    let previewHash: String
    let expiresAt: String
    let candidate: AdminConfigurationCandidate
    let configurationApplied: Bool
    func validate(organization: String, proposal: AdminConfigurationProposal, requireCurrent: Bool = true,allowHistoricalLifecycle:Bool=false) throws {
        guard schemaVersion == 1, organizationId == organization, !configurationApplied,
              previewHash.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil,
              let expiry = AdminConfigurationProposal.date(expiresAt), !requireCurrent || expiry > Date()
        else { throw AdminFoundationControlError.invalidResponse }
        try candidate.validate(proposal: proposal,allowHistoricalLifecycle:allowHistoricalLifecycle)
    }
}
struct AdminConfigurationReceipt: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let organizationId: String
    let previewId: UUID
    let previewHash: String
    let commandId: UUID
    let requestKey: UUID
    let auditId: UUID
    let snapshotId: UUID
    let targetId: UUID?
    let targetReference: String
    let kind: AdminConfigurationKind
    let code: String
    let version: Int
    let configurationApplied: Bool
    var capabilityId:UUID? = nil
    var resultingStatus:String? = nil
    var recoveredResourceId:UUID? = nil
    var affectedItems:Int? = nil
    var workflowResourceId:UUID? = nil
    var workflowActorId:UUID? = nil
    var workflowStatus:String? = nil
    var archiveSourceId:UUID? = nil
    var archiveSourceVersion:Int? = nil
    var archiveManifestId:UUID? = nil
    var archiveStatus:String? = nil
    var archiveContentHash:String? = nil
    var copyOnly:Bool? = nil
    var evidenceControl:AdminEvidenceCandidateControl? = nil
    var executionControl:AdminExecutionCandidateControl? = nil
    var executionResult:AdminExecutionResult? = nil
    var definitionControl:AdminDefinitionControl? = nil
    var packagingConversionId:UUID? = nil
    var importResult:AdminImportResult? = nil
    func validate(organization: String, preview: AdminConfigurationPreview, key: UUID) throws {
        if kind.isImport {
            guard let importResult,let control=preview.candidate.importControl else { throw AdminFoundationControlError.invalidResponse }
            try importResult.validate(control:control,kind:kind,target:targetId)
        } else if importResult != nil { throw AdminFoundationControlError.invalidResponse }
        if kind.isDefinition {
            guard let definitionControl,definitionControl==preview.candidate.definition else { throw AdminFoundationControlError.invalidResponse }
            if kind == .packagingLevel { guard let packagingConversionId,packagingConversionId != targetId else { throw AdminFoundationControlError.invalidResponse } }
            else if packagingConversionId != nil { throw AdminFoundationControlError.invalidResponse }
        } else if definitionControl != nil || packagingConversionId != nil { throw AdminFoundationControlError.invalidResponse }
        if kind.isExecution {
            guard let executionControl,executionControl==preview.candidate.execution,let executionResult else { throw AdminFoundationControlError.invalidResponse }
            try executionResult.validate(control:executionControl,kind:kind,target:targetId)
        } else if executionControl != nil || executionResult != nil { throw AdminFoundationControlError.invalidResponse }
        if kind.isEvidence {
            guard let evidenceControl,evidenceControl==preview.candidate.evidence,
                (kind != .evidenceNoteEdit || targetId==evidenceControl.commentId) else { throw AdminFoundationControlError.invalidResponse }
        } else if evidenceControl != nil { throw AdminFoundationControlError.invalidResponse }
        if kind.isArchive {
            guard let archive=preview.candidate.archive,archiveSourceId==archive.sourceId,archiveStatus==archive.resultingStatus,
                archiveContentHash==archive.contentHash,copyOnly==true,archiveSourceVersion==archive.sourceVersion,
                archiveManifestId==(kind == .configurationArchive ? targetId : archive.manifestId),
                (kind != .legalHoldRelease || targetId==archive.resourceId) else { throw AdminFoundationControlError.invalidResponse }
        } else if archiveSourceId != nil || archiveStatus != nil || archiveSourceVersion != nil || archiveManifestId != nil || archiveContentHash != nil || copyOnly != nil { throw AdminFoundationControlError.invalidResponse }
        if kind.isCapability {
            guard let control=preview.candidate.control,capabilityId==control.capabilityId,
                resultingStatus==(kind == .capabilityState ? control.requestedStatus : control.currentStatus) else { throw AdminFoundationControlError.invalidResponse }
        } else if kind.isRecovery {
            guard capabilityId==nil,let recovery=preview.candidate.recovery,recoveredResourceId==recovery.resourceId,
                resultingStatus==recovery.resultingStatus,affectedItems==recovery.itemCount,
                (kind != .jobRetry || targetId==recovery.resourceId) else { throw AdminFoundationControlError.invalidResponse }
        } else if capabilityId != nil || resultingStatus != nil { throw AdminFoundationControlError.invalidResponse }
        if !kind.isRecovery && (recoveredResourceId != nil || affectedItems != nil) { throw AdminFoundationControlError.invalidResponse }
        if kind.isWorkflowControl {
            guard let workflow=preview.candidate.workflow,workflowResourceId==workflow.resourceId,
                workflowActorId==workflow.actorId,workflowStatus==workflow.resultingStatus,
                (!kind.workflowImmediate || targetId==workflow.resourceId) else { throw AdminFoundationControlError.invalidResponse }
        } else if workflowResourceId != nil || workflowActorId != nil || workflowStatus != nil { throw AdminFoundationControlError.invalidResponse }
        guard schemaVersion == 1, organizationId == organization, configurationApplied, previewId == preview.previewId,
              previewHash == preview.previewHash, requestKey == key, commandId != key,
              kind == preview.candidate.kind, code == preview.candidate.code, version == preview.candidate.version,
              Set([commandId,auditId,snapshotId]).count == 3,
              (kind == .sequence ? (targetId == nil && targetReference == "admin.operational." + code.lowercased()) : (targetId != nil && targetReference == targetId?.uuidString.lowercased())) else { throw AdminFoundationControlError.invalidResponse }
    }
}
struct AdminConfigurationPending: Codable, Equatable, Sendable {
    let context: String
    let organizationId: String
    let proposal: AdminConfigurationProposal
    let preview: AdminConfigurationPreview
    let key: UUID
}
// D322_WIRE_END
@MainActor
protocol AdminFoundationConfigurationRepository {
    func context(organizationId: String) throws -> String
    func preview(organizationId: String, proposal: AdminConfigurationProposal) async throws -> AdminConfigurationPreview
    func confirm(organizationId: String, preview: AdminConfigurationPreview, key: UUID) async throws -> AdminConfigurationReceipt
}

@MainActor
protocol AdminFoundationArchiveRepository {
    func restoreExport(organizationId:String,receipt:AdminConfigurationReceipt) async throws -> AdminArchiveExport
}

// D333_WIRE_BEGIN
enum AdminFoundationSection: String, CaseIterable, Identifiable, Sendable {
    case approvals = "F01", units = "F02", lifecycle = "F03", calendar = "F04"
    case events = "F05", imports = "F06", sequences = "F07", evidence = "F08"
    case fields = "F09", capabilities = "F10", retention = "F11"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .approvals: return "Aprobaciones"
        case .units: return "Unidades y empaques"
        case .lifecycle: return "Estados y reservas"
        case .calendar: return "Calendarios y tareas"
        case .events: return "Eventos y reintentos"
        case .imports: return "Importaciones revisadas"
        case .sequences: return "Numeración operativa"
        case .evidence: return "Notas y evidencias"
        case .fields: return "Campos y etiquetas"
        case .capabilities: return "Capacidades y dependencias"
        case .retention: return "Conservación y archivo"
        }
    }
    var kinds: [AdminConfigurationKind] {
        AdminConfigurationKind.allCases.filter { $0.foundationSection == self }
    }
}

extension AdminConfigurationKind {
    var foundationSection: AdminFoundationSection {
        switch self {
        case .workflow, .workflowApprover, .workflowApproverRevoke, .workflowDelegate,
             .workflowDelegateRevoke, .workflowEscalate: return .approvals
        case .unit, .conversion, .packagingLevel: return .units
        case .lifecycle: return .lifecycle
        case .calendar, .jobRetry, .jobSchedule, .jobExecute, .jobCancel: return .calendar
        case .eventReplay, .eventConsume, .eventReplayExecute: return .events
        case .importStage, .importApply, .importReject: return .imports
        case .sequence, .scopedSequence: return .sequences
        case .evidencePolicy, .evidenceNoteAdd, .evidenceNoteEdit, .evidenceAttachment: return .evidence
        case .field, .scopedField, .tagDefinition: return .fields
        case .capabilityState, .capabilityDependency: return .capabilities
        case .retention, .archivePolicy, .configurationArchive, .legalHoldPlace,
             .legalHoldRelease, .archiveRestore: return .retention
        }
    }
}

struct AdminFoundationHistoryEntry: Decodable, Equatable, Identifiable, Sendable {
    let snapshotId: UUID
    let kind: AdminConfigurationKind
    let code: String
    let version: Int
    let effectiveFrom: String
    let effectiveUntil: String?
    let createdAt: String
    let checksumSha256: String
    var id: UUID { snapshotId }
    func validate(section: AdminFoundationSection) throws {
        guard kind.foundationSection == section, !code.isEmpty, code.utf8.count <= 200,
              version > 0, let start = AdminConfigurationProposal.date(effectiveFrom),
              AdminConfigurationProposal.date(createdAt) != nil,
              createdAt.range(of: "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\\.[0-9]{6}Z$", options: .regularExpression) != nil,
              checksumSha256.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil else {
            throw AdminFoundationControlError.invalidResponse
        }
        if let end = effectiveUntil {
            guard let date = AdminConfigurationProposal.date(end), date > start else {
                throw AdminFoundationControlError.invalidResponse
            }
        }
    }
}

struct AdminFoundationHistoryPage: Decodable, Equatable, Sendable {
    let schemaVersion: Int
    let organizationId: String
    let actorMembershipId: String
    let foundationCode: String
    let readOnly: Bool
    let items: [AdminFoundationHistoryEntry]
    let hasMore: Bool
    let nextCursor: UUID?
    func validate(organization: String, section: AdminFoundationSection, after: UUID? = nil) throws {
        guard schemaVersion == 1, readOnly, !organization.isEmpty, organizationId == organization,
              !actorMembershipId.isEmpty, foundationCode == section.rawValue, items.count <= 10,
              Set(items.map(\.id)).count == items.count,
              !items.contains(where: { $0.id == after }),
              hasMore ? (items.count == 10 && nextCursor == items.last?.id && nextCursor != after) : nextCursor == nil else {
            throw AdminFoundationControlError.invalidResponse
        }
        for entry in items { try entry.validate(section: section) }
        for (earlier, later) in zip(items, items.dropFirst()) {
            guard earlier.createdAt > later.createdAt || (earlier.createdAt == later.createdAt && earlier.id.uuidString > later.id.uuidString) else {
                throw AdminFoundationControlError.invalidResponse
            }
        }
    }
}
// D333_WIRE_END

@MainActor
protocol AdminFoundationHistoryRepository {
    func context(organizationId: String) throws -> String
    func history(organizationId: String, section: AdminFoundationSection, after: UUID?) async throws -> AdminFoundationHistoryPage
}
