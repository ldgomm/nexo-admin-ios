import Foundation

enum CountWire {
    static func document(_ text: String) -> Bool {
        AdminCatalogQuantityWire.matches(text,"^[A-Z0-9][A-Z0-9./_-]{0,63}$")
    }

    static func unsigned(_ raw: String, scale: Int=12) -> Decimal? {
        guard (0...12).contains(scale), raw=="0" || AdminCatalogQuantityWire.decimal(raw)==raw,
              (raw.split(separator:".").dropFirst().first?.count ?? 0)<=scale,
              let value=Decimal(string:raw,locale:Locale(identifier:"en_US_POSIX")),
              NSDecimalNumber(decimal:value).stringValue==raw else { return nil }
        return value
    }
    static func signed(_ raw: String) -> Decimal? {
        if raw.hasPrefix("-") {
            guard let n=unsigned(String(raw.dropFirst())),n>0 else { return nil }
            return -n
        }
        return unsigned(raw)
    }
    static func normalized(_ raw: String,scale: Int) -> String? {
        let text=raw.trimmingCharacters(in:.whitespacesAndNewlines).replacingOccurrences(of:",",with:".")
        let value=AdminCatalogQuantityWire.matches(text,"^0(\\.0{1,12})?$") ? "0" :
            AdminCatalogQuantityWire.decimal(text)
        guard let value, unsigned(value,scale:scale) != nil else { return nil }
        return value
    }
    static func delta(from: String,to: String) -> String? {
        guard var start=signed(from), var end=unsigned(to),start != end else { return nil }
        var change=Decimal.zero
        guard NSDecimalSubtract(&change,&end,&start,.plain) == .noError else { return nil }
        let text=NSDecimalNumber(decimal:change).stringValue
        return signed(text)==change ? text : nil
    }
    static func policy(_ rule: CatalogQuantityDependencies.Approval,version: Int?) -> Bool {
        (rule == .defined)==(version != nil) && (version ?? 1)>0
    }
}

struct PendingPhysicalCount: Codable, Equatable, Sendable {
    let sessionId, requestId, document, original, counted, reason, submittedAt, expiresAt: String
    let isRequester, canDecide, sourceCurrent: Bool
    var measurement: CountMeasurement?=nil

    func validate(at: Date) throws {
        guard AdminCatalogQuantityWire.uuid(sessionId),AdminCatalogQuantityWire.uuid(requestId),sessionId != requestId,
              CountWire.document(document),CountWire.delta(from:original,to:counted) != nil,
              CatalogPolicyReceipt<PhysicalCount>.validReason(reason),
              let submitted=AdminCatalogControlWire.timestamp(submittedAt),submitted<=at,
              let deadline=AdminCatalogControlWire.timestamp(expiresAt),deadline>submitted,
              !sourceCurrent || deadline>at, !(isRequester && canDecide)
        else { throw AdminCatalogControlError.invalidResponse }
    }
}

struct PhysicalCountBalance: Codable, Equatable, Identifiable, Sendable {
    enum Block: String,Codable,Sendable {
        case inactive="INACTIVE", unit="UNIT", trace="TRACEABILITY"
        var message: String {
            switch self {
            case .inactive: return "Revisa la vigencia del artículo, su política y la bodega."
            case .unit: return "Comprueba que la unidad del saldo coincida con la política de stock y siga vigente."
            case .trace: return "Este artículo requiere identificar lotes o series. El conteo por saldo está bloqueado."
            }
        }
    }
    let balanceId, branchId, branchName, warehouseId, warehouseName, unitCode: String
    let balanceVersion, unitVersion, scale: Int
    let onHand, reserved, damaged: String
    let blocked: Block?
    let occupied: Bool
    let pending: PendingPhysicalCount?
    var id: String { balanceId }
    var label: String { branchName+" · "+warehouseName }

    func accepts(_ amount: String) -> Bool {
        guard blocked==nil, var held=CountWire.unsigned(reserved),var loss=CountWire.unsigned(damaged),
              let total=CountWire.unsigned(amount,scale:scale), CountWire.delta(from:onHand,to:amount) != nil
        else { return false }
        var minimum=Decimal.zero
        return NSDecimalAdd(&minimum,&held,&loss,.plain) == .noError && minimum<=total
    }

    func validate(branch: String?,at: Date,policy: CatalogQuantityDependencies.Approval) throws {
        guard AdminCatalogQuantityWire.uuid(balanceId), balanceVersion>0, unitVersion>0, (0...12).contains(scale),
              AdminCatalogControlWire.id(branchId), branch==nil || branch==branchId,
              AdminCatalogControlWire.id(warehouseId), !branchName.isEmpty, !warehouseName.isEmpty,
              AdminCatalogQuantityWire.matches(unitCode,"^[a-z][a-z0-9._-]{0,31}$"),
              CountWire.signed(onHand) != nil, CountWire.unsigned(reserved) != nil, CountWire.unsigned(damaged) != nil
        else { throw AdminCatalogControlError.invalidResponse }
        if let pending {
            try pending.validate(at:at)
            guard occupied, !pending.canDecide || policy == .defined,
                  !pending.sourceCurrent || (pending.original==onHand && policy == .defined && accepts(pending.counted))
            else { throw AdminCatalogControlError.invalidResponse }
        }
    }

    func input(version: Int, action: PhysicalCount.Operation,document: String,amount: String,
               measurement: CountMeasurement?=nil) -> [String:String]? {
        guard CountWire.document(document), version>0,
              measurement==nil || measurement?.total==amount,
              action == .submit || measurement==pending?.measurement else { return nil }
        switch action {
        case .submit:
            guard !occupied, pending==nil, accepts(amount), measurement?.presentation.matches(self) ?? true else { return nil }
        case .approve,.reject,.withdraw:
            guard let pending, pending.document==document,pending.counted==amount,
                  action == .withdraw ? pending.isRequester : pending.canDecide,
                  action != .approve || (pending.sourceCurrent && accepts(amount)) else { return nil }
        }
        var fields=["expectedVersion":String(version),"balanceId":balanceId,"balanceVersion":String(balanceVersion),
                "branchId":branchId,"warehouseId":warehouseId,"document":document,"counted":amount,
                "operation":action.rawValue,"requestId":pending?.requestId ?? ""]
        if let measurement { fields.merge(measurement.input,uniquingKeysWith:{ a,_ in a }) }
        return fields
    }
}

struct PhysicalCountPage: Codable, Sendable {
    let itemId,after: String
    let expectedVersion: Int
    let approvalPolicy: CatalogQuantityDependencies.Approval
    let approvalVersion: Int?
    let balances: [PhysicalCountBalance]
    let next: String?
    var presentations: [CountPresentation]?=nil

    func validate(item: AdminCatalogControlItem, cursor: String, at: Date) throws {
        guard itemId==item.id,expectedVersion==item.version,cursor==after,after.isEmpty || AdminCatalogQuantityWire.uuid(after),
              balances.count<=20, next==nil || (balances.count==20 && next==balances.last?.id),
              CountWire.policy(approvalPolicy,version:approvalVersion)
        else { throw AdminCatalogControlError.invalidResponse }
        let choices=presentations ?? []
        guard Set(choices.map(\.id)).count==choices.count,Set(choices.map(\.sourceCode)).count==choices.count,
              Set(choices.map(\.code)).count==choices.count,Set(choices.map(\.conversionId)).count==choices.count,
              choices.isEmpty || choices.allSatisfy({ $0.unitCode==item.unitCode })
        else { throw AdminCatalogControlError.invalidResponse }
        for choice in choices { try choice.validate(product:itemId,at:at,current:true) }
        var lower=cursor
        for balance in balances {
            guard balance.id>lower else { throw AdminCatalogControlError.invalidResponse }
            try balance.validate(branch:item.branchId,at:at,policy:approvalPolicy)
            if let p=balance.pending,let m=p.measurement {
                try m.validate(product:itemId,balance:balance,amount:p.counted,at:at,current:p.sourceCurrent)
                if p.sourceCurrent && !choices.contains(m.presentation) { throw AdminCatalogControlError.invalidResponse }
            }
            lower=balance.id
        }
    }
}

struct PhysicalCount: CatalogPolicyImpact {
    static let path=CatalogPolicyPath.physicalCount
    static let confirmation="RECORD_COUNT"
    static let minimumReason=8
    enum Operation: String, Codable, Sendable {
        case submit="SUBMIT", approve="APPROVE", reject="REJECT", withdraw="WITHDRAW"
        var action: String {
            switch self {
            case .submit: return "Solicitar aprobación"
            case .approve: return "Aprobar y registrar movimiento"
            case .reject: return "Rechazar conteo"
            case .withdraw: return "Retirar solicitud"
            }
        }
        var status: String {
            switch self {
            case .submit: return "SUBMITTED"
            case .approve: return "APPLIED"
            case .reject: return "REJECTED"
            case .withdraw: return "WITHDRAWN"
            }
        }
        var description: String {
            switch self {
            case .submit: return "Enviado a revisión"
            case .approve: return "Movimiento registrado"
            case .reject: return "Rechazado"
            case .withdraw: return "Retirado"
            }
        }
    }
    struct Outcome: Codable, Equatable, Sendable {
        let status,sessionId,lineId,requestId,balanceAfter,recordedAt: String
        let decisionId,movementId: String?
        var conversionSnapshotId: String?=nil
    }
    let itemId,document,original,counted,variance,movement: String
    let operation: Operation
    let expectedVersion: Int
    let balance: PhysicalCountBalance
    let approvalPolicy: CatalogQuantityDependencies.Approval
    let approvalVersion: Int?
    var measurement: CountMeasurement?=nil
    var input: [String:String] {
        balance.input(version:expectedVersion,action:operation,document:document,amount:counted,measurement:measurement) ?? [:]
    }
    var allowed: Bool { !input.isEmpty && (operation == .withdraw || approvalPolicy == .defined) }

    func validate(item: AdminCatalogControlItem?,at: Date) throws {
        try balance.validate(branch:item?.branchId,at:at,policy:approvalPolicy)
        if let measurement {
            let current=operation == .submit || operation == .approve
            try measurement.validate(product:itemId,balance:balance,amount:counted,at:at,current:current)
            guard !current || item==nil || measurement.presentation.unitCode==item?.unitCode
            else { throw AdminCatalogControlError.invalidResponse }
        }
        guard AdminCatalogControlWire.id(itemId),allowed, CountWire.policy(approvalPolicy,version:approvalVersion),
              item==nil || (item?.id==itemId && item?.version==expectedVersion),
              original==(balance.pending?.original ?? balance.onHand),
              CountWire.delta(from:original,to:counted)==variance,
              movement==(operation == .approve ? (variance.hasPrefix("-") ? "COUNT_LOSS" : "COUNT_GAIN") : "NONE")
        else { throw AdminCatalogControlError.invalidResponse }
    }

    func validate(outcome v: Outcome) throws -> Date {
        let ids=[v.sessionId,v.lineId,v.requestId]+[v.decisionId,v.movementId,v.conversionSnapshotId].compactMap { $0 }
        guard ids.allSatisfy(AdminCatalogQuantityWire.uuid), Set(ids).count==ids.count,
              v.status==operation.status, let when=AdminCatalogControlWire.timestamp(v.recordedAt),
              (v.movementId != nil)==(operation == .approve),
              (v.conversionSnapshotId != nil)==(measurement != nil && operation == .approve),
              v.conversionSnapshotId==nil || v.conversionSnapshotId != measurement?.presentation.conversionId,
              (v.decisionId != nil)==(operation == .approve || operation == .reject),
              v.balanceAfter==(operation == .approve ? counted : balance.onHand),
              balance.pending.map({ $0.sessionId==v.sessionId && $0.requestId==v.requestId }) ?? (operation == .submit)
        else { throw AdminCatalogControlError.invalidResponse }
        return when
    }
}
