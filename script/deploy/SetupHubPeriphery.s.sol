// SPDX-License-Identifier: BUSL-1.1
pragma solidity 0.8.28;

import {Script} from "forge-std/Script.sol";

import {MulticallUpgradeable} from "@openzeppelin/contracts-upgradeable/utils/MulticallUpgradeable.sol";
import {UpgradeableBeacon} from "@openzeppelin/contracts/proxy/beacon/UpgradeableBeacon.sol";
import {Address} from "@openzeppelin/contracts/utils/Address.sol";

import {AMGovCalldata} from "@makina-core-script/deploy/utils/AMGovCalldata.sol";

import {FlashloanAggregator} from "../../src/flashloans/FlashloanAggregator.sol";
import {HubPeripheryFactory} from "../../src/factories/HubPeripheryFactory.sol";
import {HubPeripheryRegistry} from "../../src/registries/HubPeripheryRegistry.sol";
import {IHubPeripheryRegistry} from "../../src/interfaces/IHubPeripheryRegistry.sol";
import {MachineShareOracleFactory} from "../../src/factories/MachineShareOracleFactory.sol";
import {MetaMorphoOracleFactory} from "../../src/factories/MetaMorphoOracleFactory.sol";

import {Base} from "../../test/base/Base.sol";

/// @notice Wires the hub periphery deployed by `DeployHubPeriphery`: the HubPeripheryRegistry setters (periphery
///         factory, security module beacon, component beacons under their implementation ids), then the
///         AccessManager function roles listed by `Base.hubPeripheryAMFunctionRoles`, unless `SKIP_AM_SETUP`.
/// @dev Every call requires ADMIN_ROLE on the hub AccessManager, so the list is one batch, submitted in order.
///
/// Modes, selected by the `VIEW_MODE` env var:
///   - Broadcast (default): sends the calls, the AccessManager function roles in a single multicall, from an
///     account holding ADMIN_ROLE (staging deployments).
///   - View (`VIEW_MODE=true`): logs each call's target and calldata, alongside its `AccessManager.schedule`
///     wrapper, sends nothing.
///
/// Env vars (unless `setFilenames` was called):
///   HUB_PERIPHERY_INPUT_FILENAME  - hub periphery input file holding the AccessManager address
///                                   (under script/deploy/inputs/hub-peripheries/), also naming the implementation
///                                   ids input file (under script/deploy/inputs/implem-ids/)
///   HUB_PERIPHERY_OUTPUT_FILENAME - hub periphery output file holding the deployed contract addresses
///                                   (under script/deploy/outputs/hub-peripheries/)
///   VIEW_MODE (optional)          - true for view mode, unset or false for broadcast mode
///   SKIP_AM_SETUP (optional)      - if true, skips the AccessManager function roles, leaving every function
///                                   restricted to ADMIN_ROLE (for staging deployments)
contract SetupHubPeriphery is Base, Script, AMGovCalldata {
    string public inputJson;
    string public implemIdsJson;
    string public outputJson;

    bool public viewMode;
    bool public skipAMSetup;

    /// @dev In execution order.
    Call[] public calls;

    /// @dev Test hook to set the input and output filenames explicitly, instead of having `run` resolve them from
    ///      the env vars. The implementation ids input file has the same name as the hub periphery input file.
    function setFilenames(string memory inputFilename, string memory outputFilename) public {
        string memory basePath = string.concat(vm.projectRoot(), "/script/deploy/");

        inputJson = vm.readFile(string.concat(basePath, "inputs/hub-peripheries/", inputFilename));
        implemIdsJson = vm.readFile(string.concat(basePath, "inputs/implem-ids/", inputFilename));
        outputJson = vm.readFile(string.concat(basePath, "outputs/hub-peripheries/", outputFilename));
    }

    function setViewMode(bool _viewMode) public {
        viewMode = _viewMode;
    }

    /// @dev Test hook: skips the AccessManager function roles.
    function setSkipAMSetup(bool _skip) public {
        skipAMSetup = _skip;
    }

    /// @dev Reads `VIEW_MODE` and `SKIP_AM_SETUP`, and calls `setFilenames` with this script's env vars.
    function loadParamsFromEnv() public {
        viewMode = vm.envOr("VIEW_MODE", false);
        skipAMSetup = vm.envOr("SKIP_AM_SETUP", false);
        setFilenames(vm.envString("HUB_PERIPHERY_INPUT_FILENAME"), vm.envString("HUB_PERIPHERY_OUTPUT_FILENAME"));
    }

    function run() public {
        if (bytes(inputJson).length == 0) {
            loadParamsFromEnv();
        }

        _buildCalls();

        if (viewMode) {
            for (uint256 i; i < calls.length; ++i) {
                _logCall(calls[i]);
            }
            return;
        }

        vm.startBroadcast();

        for (uint256 i; i < calls.length; ++i) {
            Address.functionCall(calls[i].target, calls[i].data);
        }

        vm.stopBroadcast();
    }

    function callsLength() public view returns (uint256) {
        return calls.length;
    }

    /// @dev Pushes the calls, in execution order.
    function _buildCalls() internal {
        HubPeriphery memory deployment = _deployedHubPeriphery();
        address registry = address(deployment.hubPeripheryRegistry);

        // Registry wiring
        _pushCall(
            "HubPeripheryRegistry.setPeripheryFactory",
            registry,
            abi.encodeCall(IHubPeripheryRegistry.setPeripheryFactory, (address(deployment.hubPeripheryFactory)))
        );
        _pushCall(
            "HubPeripheryRegistry.setSecurityModuleBeacon",
            registry,
            abi.encodeCall(IHubPeripheryRegistry.setSecurityModuleBeacon, (address(deployment.securityModuleBeacon)))
        );

        uint16 implemId = _implemId(".directDepositorImplemId");
        _pushCall(
            string.concat("HubPeripheryRegistry.setDepositorBeacon, implem id ", vm.toString(uint256(implemId))),
            registry,
            abi.encodeCall(
                IHubPeripheryRegistry.setDepositorBeacon, (implemId, address(deployment.directDepositorBeacon))
            )
        );

        implemId = _implemId(".asyncRedeemerImplemId");
        _pushCall(
            string.concat("HubPeripheryRegistry.setRedeemerBeacon, implem id ", vm.toString(uint256(implemId))),
            registry,
            abi.encodeCall(IHubPeripheryRegistry.setRedeemerBeacon, (implemId, address(deployment.asyncRedeemerBeacon)))
        );

        implemId = _implemId(".asyncRedeemerFeeImplemId");
        _pushCall(
            string.concat("HubPeripheryRegistry.setRedeemerBeacon, implem id ", vm.toString(uint256(implemId))),
            registry,
            abi.encodeCall(
                IHubPeripheryRegistry.setRedeemerBeacon, (implemId, address(deployment.asyncRedeemerFeeBeacon))
            )
        );

        implemId = _implemId(".watermarkFeeManagerImplemId");
        _pushCall(
            string.concat("HubPeripheryRegistry.setFeeManagerBeacon, implem id ", vm.toString(uint256(implemId))),
            registry,
            abi.encodeCall(
                IHubPeripheryRegistry.setFeeManagerBeacon, (implemId, address(deployment.watermarkFeeManagerBeacon))
            )
        );

        if (!skipAMSetup) {
            // AccessManager function roles: one call each in view mode, for each to get its `schedule` wrapper, a
            // single multicall otherwise
            address accessManager = vm.parseJsonAddress(inputJson, ".accessManager");
            AMFunctionRole[] memory functionRoles = hubPeripheryAMFunctionRoles(deployment);
            bytes[] memory amCalls = new bytes[](functionRoles.length);
            for (uint256 i; i < functionRoles.length; ++i) {
                amCalls[i] = _setTargetFunctionRoleCall(functionRoles[i]);
                if (viewMode) {
                    _pushCall(
                        string.concat("AccessManager.setTargetFunctionRole ", functionRoles[i].targetName),
                        accessManager,
                        amCalls[i]
                    );
                }
            }
            if (!viewMode) {
                _pushCall(
                    "AccessManager.multicall setTargetFunctionRole",
                    accessManager,
                    abi.encodeCall(MulticallUpgradeable.multicall, (amCalls))
                );
            }
        }
    }

    /// @dev The hub periphery of the output file.
    function _deployedHubPeriphery() internal view returns (HubPeriphery memory) {
        return HubPeriphery({
            flashloanAggregator: FlashloanAggregator(_deployed("FlashloanAggregator")),
            hubPeripheryRegistry: HubPeripheryRegistry(_deployed("HubPeripheryRegistry")),
            hubPeripheryFactory: HubPeripheryFactory(_deployed("HubPeripheryFactory")),
            directDepositorBeacon: UpgradeableBeacon(_deployed("DirectDepositorBeacon")),
            asyncRedeemerBeacon: UpgradeableBeacon(_deployed("AsyncRedeemerBeacon")),
            asyncRedeemerFeeBeacon: UpgradeableBeacon(_deployed("AsyncRedeemerFeeBeacon")),
            watermarkFeeManagerBeacon: UpgradeableBeacon(_deployed("WatermarkFeeManagerBeacon")),
            securityModuleBeacon: UpgradeableBeacon(_deployed("SecurityModuleBeacon")),
            metaMorphoOracleFactory: MetaMorphoOracleFactory(_deployed("MetaMorphoOracleFactory")),
            machineShareOracleBeacon: UpgradeableBeacon(_deployed("MachineShareOracleBeacon")),
            machineShareOracleFactory: MachineShareOracleFactory(_deployed("MachineShareOracleFactory"))
        });
    }

    /// @dev An address of the hub periphery output file.
    function _deployed(string memory key) internal view returns (address) {
        return vm.parseJsonAddress(outputJson, string.concat(".", key));
    }

    function _implemId(string memory key) internal view returns (uint16) {
        return uint16(vm.parseJsonUint(implemIdsJson, key));
    }

    function _pushCall(string memory label, address target, bytes memory data) internal {
        calls.push(Call({label: label, target: target, data: data}));
    }
}
