//
//  AdminProfileCapabilityDTOContractTests.swift
//  Nexo Admin
//
//  Created by José Ruiz on 8/9/26.
//

import Foundation
import XCTest
@testable import Nexo_Admin

final class AdminProfileCapabilityDTOContractTests: XCTestCase {
    func testDecodesBusinessProfileCollectionContract() throws {
        let data = Data(
            """
            {
              "organizationId": "org_public",
              "businessProfiles": [{
                "id": "11111111-1111-4111-8111-111111111111",
                "profileCode": "retail_ec",
                "displayName": "Retail Ecuador",
                "status": "active",
                "version": 3,
                "configurationOnly": true,
                "effectiveFrom": "2026-09-08T10:00:00Z",
                "effectiveTo": null,
                "createdAt": "2026-09-08T09:00:00Z",
                "definitionStatus": "complete",
                "capabilityBundle": {
                  "id": "22222222-2222-4222-8222-222222222222",
                  "bundleCode": "retail_core",
                  "displayName": "Retail Core",
                  "status": "active"
                },
                "issueCount": 0,
                "validOperationalContext": true
              }]
            }
            """.utf8
        )

        let decoded = try JSONDecoder().decode(AdminBusinessProfilesResponseDTO.self, from: data)

        XCTAssertEqual(decoded.organizationId, "org_public")
        XCTAssertEqual(decoded.businessProfiles.count, 1)
        XCTAssertEqual(decoded.businessProfiles[0].profileCode, "retail_ec")
        XCTAssertEqual(decoded.businessProfiles[0].capabilityBundle.bundleCode, "retail_core")
        XCTAssertTrue(decoded.businessProfiles[0].validOperationalContext)
    }

    func testDecodesCapabilityAndReadinessContracts() throws {
        let capabilitiesData = Data(
            """
            {
              "organizationId": "org_public",
              "capabilities": [{
                "id": "33333333-3333-4333-8333-333333333333",
                "capabilityCode": "sales.core",
                "ownerDomain": "sales",
                "status": "ready",
                "version": 7,
                "implementationRef": "server:sales",
                "migrationRef": "V3104",
                "permissionRef": "sales.view",
                "countryGateRef": "EC",
                "professionalGateRef": null,
                "accountingGateRef": "accounting.ready",
                "uiVisible": true,
                "effectiveFrom": "2026-09-08T10:00:00Z",
                "effectiveTo": null,
                "issueCount": 0,
                "ready": true,
                "dependencyCount": 2,
                "gateCount": 4,
                "readyGateCount": 4
              }]
            }
            """.utf8
        )
        let readinessData = Data(
            """
            {
              "organizationId": "org_public",
              "ready": true,
              "overallStatus": "ready",
              "generatedAt": "2026-09-08T15:00:00Z",
              "businessProfiles": {"total": 2, "ready": 1, "blocked": 1},
              "capabilities": {"total": 8, "ready": 7, "blocked": 1}
            }
            """.utf8
        )

        let capabilities = try JSONDecoder().decode(AdminCapabilitiesResponseDTO.self, from: capabilitiesData)
        let readiness = try JSONDecoder().decode(AdminProfileCapabilityReadinessDTO.self, from: readinessData)

        XCTAssertEqual(capabilities.capabilities[0].capabilityCode, "sales.core")
        XCTAssertNil(capabilities.capabilities[0].professionalGateRef)
        XCTAssertEqual(capabilities.capabilities[0].readyGateCount, 4)
        XCTAssertTrue(readiness.ready)
        XCTAssertEqual(readiness.businessProfiles.blocked, 1)
        XCTAssertEqual(readiness.capabilities.total, 8)
    }

    func testEmptyCollectionsDecodeAsEmptyInsteadOfFailure() throws {
        let profiles = try JSONDecoder().decode(
            AdminBusinessProfilesResponseDTO.self,
            from: Data(#"{"organizationId":"org_public","businessProfiles":[]}"#.utf8)
        )
        let bundles = try JSONDecoder().decode(
            AdminCapabilityBundlesResponseDTO.self,
            from: Data(#"{"organizationId":"org_public","capabilityBundles":[]}"#.utf8)
        )
        let capabilities = try JSONDecoder().decode(
            AdminCapabilitiesResponseDTO.self,
            from: Data(#"{"organizationId":"org_public","capabilities":[]}"#.utf8)
        )

        XCTAssertTrue(profiles.businessProfiles.isEmpty)
        XCTAssertTrue(bundles.capabilityBundles.isEmpty)
        XCTAssertTrue(capabilities.capabilities.isEmpty)
    }

    func testDecodesHistoryAndLifecycleResultContract() throws {
        let historyData = Data(
            """
            {
              "organizationId": "org_public",
              "businessProfileId": "11111111-1111-4111-8111-111111111111",
              "profileCode": "retail_ec",
              "history": [{
                "id": "55555555-5555-4555-8555-555555555555",
                "priorStatus": null,
                "resultingStatus": "active",
                "effectiveAt": "2026-09-08T15:00:00Z",
                "changedAt": "2026-09-08T15:00:01Z",
                "changedBy": "user_public",
                "reason": "Activación inicial"
              }]
            }
            """.utf8
        )
        let lifecycleData = Data(
            """
            {
              "organizationId": "org_public",
              "resourceType": "businessProfile",
              "resourceId": "11111111-1111-4111-8111-111111111111",
              "resourceCode": "retail_ec",
              "resourceStatus": "active",
              "planId": "44444444-4444-4444-8444-444444444444",
              "planStatus": "applied",
              "result": "applied",
              "reason": "Activación inicial",
              "effectiveAt": "2026-09-08T15:00:00Z",
              "requestedAt": "2026-09-08T14:59:59Z",
              "appliedAt": "2026-09-08T15:00:01Z",
              "idempotencyReplayed": false
            }
            """.utf8
        )

        let history = try JSONDecoder().decode(AdminBusinessProfileHistoryResponseDTO.self, from: historyData)
        let lifecycle = try JSONDecoder().decode(AdminProfileCapabilityLifecycleResultDTO.self, from: lifecycleData)

        XCTAssertNil(history.history[0].priorStatus)
        XCTAssertEqual(history.history[0].resultingStatus, "active")
        XCTAssertEqual(lifecycle.resourceType, "businessProfile")
        XCTAssertEqual(lifecycle.planStatus, "applied")
        XCTAssertFalse(lifecycle.idempotencyReplayed)
    }

    func testLifecycleRequestEncodesOnlyBackendFields() throws {
        let request = AdminProfileCapabilityLifecycleRequestDTO(
            requestedStatus: "INACTIVE",
            reason: "Ventana de mantenimiento",
            effectiveAt: nil
        )

        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any]
        )

        XCTAssertEqual(Set(object.keys), ["requestedStatus", "reason"])
        XCTAssertEqual(object["requestedStatus"] as? String, "INACTIVE")
        XCTAssertEqual(object["reason"] as? String, "Ventana de mantenimiento")
        XCTAssertNil(object["effectiveAt"])
    }
}
