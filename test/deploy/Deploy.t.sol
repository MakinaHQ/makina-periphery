// SPDX-License-Identifier: BUSL-1.1
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";

import {IAccessManager} from "@openzeppelin/contracts/access/manager/IAccessManager.sol";
import {
    AccessManagerUpgradeable
} from "@openzeppelin/contracts-upgradeable/access/manager/AccessManagerUpgradeable.sol";
import {ProxyAdmin} from "@openzeppelin/contracts/proxy/transparent/ProxyAdmin.sol";
import {UpgradeableBeacon} from "@openzeppelin/contracts/proxy/beacon/UpgradeableBeacon.sol";

import {Constants as CoreConstants} from "@makina-core-test/utils/Constants.sol";
import {Roles} from "@makina-core/libraries/Roles.sol";
import {CreateXUtils} from "@makina-core-script/deploy/utils/CreateXUtils.sol";

import {AsyncRedeemer} from "src/redeemers/AsyncRedeemer.sol";
import {AsyncRedeemerFee} from "src/redeemers/AsyncRedeemerFee.sol";
import {DirectDepositor} from "src/depositors/DirectDepositor.sol";
import {FlashloanAggregator} from "src/flashloans/FlashloanAggregator.sol";
import {IHubPeripheryFactory} from "src/interfaces/IHubPeripheryFactory.sol";
import {IHubPeripheryRegistry} from "src/interfaces/IHubPeripheryRegistry.sol";
import {IMachineShareOracleFactory} from "src/interfaces/IMachineShareOracleFactory.sol";
import {IMetaMorphoOracleFactory} from "src/interfaces/IMetaMorphoOracleFactory.sol";
import {ICoreRegistry} from "@makina-core/interfaces/ICoreRegistry.sol";
import {SecurityModule} from "src/security-module/SecurityModule.sol";
import {WatermarkFeeManager} from "src/fee-managers/WatermarkFeeManager.sol";

import {DeployAsyncRedeemer} from "script/deploy/DeployAsyncRedeemer.s.sol";
import {DeployAsyncRedeemerFee} from "script/deploy/DeployAsyncRedeemerFee.s.sol";
import {DeployDirectDepositor} from "script/deploy/DeployDirectDepositor.s.sol";
import {DeployHubPeriphery} from "script/deploy/DeployHubPeriphery.s.sol";
import {DeploySecurityModule} from "script/deploy/DeploySecurityModule.s.sol";
import {DeploySpokePeriphery} from "script/deploy/DeploySpokePeriphery.s.sol";
import {DeployWatermarkFeeManager} from "script/deploy/DeployWatermarkFeeManager.s.sol";
import {SetupHubPeriphery} from "script/deploy/SetupHubPeriphery.s.sol";

import {Base} from "../base/Base.sol";

/// @dev Deployments made by the test itself (the foreign spoke core) go through CreateX from the broadcaster, like the
///      scripts do, so that their addresses match the fixtures.
contract Deploy_Scripts_Test is Base, Test, CoreConstants, CreateXUtils {
    /// @dev Admin of the live Mainnet AccessManager the test hub periphery is bound to, see `_forkHubChain`.
    address internal constant LIVE_AM_ADMIN = 0xae7f67EE9B8c465ACE4a1ec1138FaA483d93691A;

    // Scripts to test
    DeployHubPeriphery public deployHubPeriphery;
    SetupHubPeriphery public setupHubPeriphery;
    DeploySecurityModule public deploySecurityModule;
    DeployDirectDepositor public deployDirectDepositor;
    DeployAsyncRedeemer public deployAsyncRedeemer;
    DeployAsyncRedeemerFee public deployAsyncRedeemerFee;
    DeployWatermarkFeeManager public deployWatermarkFeeManager;

    DeploySpokePeriphery public deploySpokePeriphery;

    function test_LoadParamsFromEnv() public {
        string memory basePath = string.concat(vm.projectRoot(), "/script/deploy/");
        string memory hubFilename = _hubTestFilename();
        string memory spokeFilename = _spokeTestFilename();
        address peripheryFactory = vm.parseJsonAddress(
            vm.readFile(string.concat(basePath, "outputs/hub-peripheries/", hubFilename)), ".HubPeripheryFactory"
        );

        vm.setEnv("HUB_PERIPHERY_INPUT_FILENAME", hubFilename);
        vm.setEnv("HUB_PERIPHERY_OUTPUT_FILENAME", hubFilename);
        deployHubPeriphery = new DeployHubPeriphery();
        deployHubPeriphery.loadParamsFromEnv();

        assertEq(deployHubPeriphery.outputPath(), string.concat(basePath, "outputs/hub-peripheries/", hubFilename));
        assertTrue(vm.parseJsonAddress(deployHubPeriphery.inputJson(), ".hubCoreRegistry") != address(0));

        // The setup script reads VIEW_MODE and SKIP_AM_SETUP, and the deployed addresses from the hub periphery output
        // file
        vm.setEnv("VIEW_MODE", "true");
        vm.setEnv("SKIP_AM_SETUP", "true");
        setupHubPeriphery = new SetupHubPeriphery();
        setupHubPeriphery.loadParamsFromEnv();

        assertTrue(setupHubPeriphery.viewMode());
        assertTrue(setupHubPeriphery.skipAMSetup());
        assertTrue(vm.parseJsonAddress(setupHubPeriphery.inputJson(), ".accessManager") != address(0));
        assertEq(vm.parseJsonAddress(setupHubPeriphery.outputJson(), ".HubPeripheryFactory"), peripheryFactory);
        assertEq(
            vm.parseJsonUint(setupHubPeriphery.implemIdsJson(), ".directDepositorImplemId"),
            _implemId(".directDepositorImplemId")
        );
        vm.setEnv("SKIP_AM_SETUP", "false");

        // The instance scripts read the factory from the hub periphery output file, and their implementation id from
        // the implementation ids input file
        vm.setEnv("HUB_STRAT_INPUT_FILENAME", hubFilename);
        vm.setEnv("HUB_STRAT_OUTPUT_FILENAME", hubFilename);
        vm.setEnv("VIEW_MODE", "false");
        deploySecurityModule = new DeploySecurityModule();
        deploySecurityModule.loadParamsFromEnv();

        assertFalse(deploySecurityModule.viewMode());
        assertEq(deploySecurityModule.peripheryFactory(), peripheryFactory);
        assertEq(deploySecurityModule.outputPath(), string.concat(basePath, "outputs/security-modules/", hubFilename));
        assertTrue(vm.parseJsonAddress(deploySecurityModule.inputJson(), ".machineShare") != address(0));

        deployDirectDepositor = new DeployDirectDepositor();
        deployDirectDepositor.loadParamsFromEnv();

        assertEq(deployDirectDepositor.peripheryFactory(), peripheryFactory);
        assertEq(deployDirectDepositor.implemId(), _implemId(".directDepositorImplemId"));
        assertEq(
            deployDirectDepositor.outputPath(),
            string.concat(basePath, "outputs/depositors/direct-depositors/", hubFilename)
        );

        deployAsyncRedeemer = new DeployAsyncRedeemer();
        deployAsyncRedeemer.loadParamsFromEnv();

        assertEq(deployAsyncRedeemer.peripheryFactory(), peripheryFactory);
        assertEq(deployAsyncRedeemer.implemId(), _implemId(".asyncRedeemerImplemId"));
        assertEq(
            deployAsyncRedeemer.outputPath(), string.concat(basePath, "outputs/redeemers/async-redeemers/", hubFilename)
        );

        deployAsyncRedeemerFee = new DeployAsyncRedeemerFee();
        deployAsyncRedeemerFee.loadParamsFromEnv();

        assertEq(deployAsyncRedeemerFee.peripheryFactory(), peripheryFactory);
        assertEq(deployAsyncRedeemerFee.implemId(), _implemId(".asyncRedeemerFeeImplemId"));
        assertEq(
            deployAsyncRedeemerFee.outputPath(),
            string.concat(basePath, "outputs/redeemers/async-redeemer-fees/", hubFilename)
        );

        // In view mode, no output file is resolved
        vm.setEnv("VIEW_MODE", "true");
        deployWatermarkFeeManager = new DeployWatermarkFeeManager();
        deployWatermarkFeeManager.loadParamsFromEnv();

        assertTrue(deployWatermarkFeeManager.viewMode());
        assertEq(deployWatermarkFeeManager.peripheryFactory(), peripheryFactory);
        assertEq(deployWatermarkFeeManager.implemId(), _implemId(".watermarkFeeManagerImplemId"));
        assertEq(deployWatermarkFeeManager.outputPath(), "");

        vm.setEnv("SPOKE_PERIPHERY_INPUT_FILENAME", spokeFilename);
        vm.setEnv("SPOKE_PERIPHERY_OUTPUT_FILENAME", spokeFilename);
        deploySpokePeriphery = new DeploySpokePeriphery();
        deploySpokePeriphery.loadParamsFromEnv();

        assertEq(
            deploySpokePeriphery.outputPath(), string.concat(basePath, "outputs/spoke-peripheries/", spokeFilename)
        );
        assertTrue(
            vm.parseJsonAddress(deploySpokePeriphery.inputJson(), ".flashloanProviders.aaveV3AddressProvider")
                != address(0)
        );
    }

    function testScript_DeployHubPeriphery() public {
        _forkHubChain();

        HubPeriphery memory hubPeripheryDeployment = _deployHubPeriphery();

        // Check that FlashloanAggregator is correctly set up
        FlashloanProviders memory flProviders =
            parseFlashloanProviders(deployHubPeriphery.inputJson(), ".flashloanProviders");
        assertEq(address(hubPeripheryDeployment.flashloanAggregator.balancerV2Pool()), flProviders.balancerV2Pool);
        assertEq(address(hubPeripheryDeployment.flashloanAggregator.balancerV3Pool()), flProviders.balancerV3Pool);
        assertEq(address(hubPeripheryDeployment.flashloanAggregator.morphoPool()), flProviders.morphoPool);
        assertEq(address(hubPeripheryDeployment.flashloanAggregator.dssFlash()), flProviders.dssFlash);
        assertEq(
            address(hubPeripheryDeployment.flashloanAggregator.aaveV3AddressProvider()),
            flProviders.aaveV3AddressProvider
        );
        assertEq(address(hubPeripheryDeployment.flashloanAggregator.dai()), flProviders.dai);

        // Check that the deployment matches the committed record
        string memory outputJson = _record("hub-peripheries", _hubTestFilename());
        assertEq(
            vm.parseJsonAddress(outputJson, ".FlashloanAggregator"), address(hubPeripheryDeployment.flashloanAggregator)
        );
        assertEq(
            vm.parseJsonAddress(outputJson, ".HubPeripheryFactory"), address(hubPeripheryDeployment.hubPeripheryFactory)
        );
    }

    function testScript_DeployHubPeriphery_RevertWhen_AlreadyDeployed() public {
        _forkHubChain();

        HubPeriphery memory hubPeripheryDeployment = _deployHubPeriphery();

        // The FlashloanAggregator is the first CREATE3 deployment, so a second run from the same deployer fails there
        address occupied = address(hubPeripheryDeployment.flashloanAggregator);

        deployHubPeriphery = new DeployHubPeriphery();
        deployHubPeriphery.setFilenames(_hubTestFilename(), "");
        vm.expectRevert(
            bytes(string.concat("DeployPeriphery: CREATE3 target already has code: ", vm.toString(occupied)))
        );
        deployHubPeriphery.run();
    }

    function testScript_SetupHubPeriphery() public {
        _forkHubChain();

        HubPeriphery memory hubPeripheryDeployment = _deployHubPeriphery();

        // Setup, broadcast from the broadcaster holding ADMIN_ROLE
        setupHubPeriphery = new SetupHubPeriphery();
        setupHubPeriphery.setFilenames(_hubTestFilename(), _hubTestFilename());
        setupHubPeriphery.run();

        // Check that HubPeripheryRegistry is correctly set up
        _assertHubPeripheryRegistrySetup(hubPeripheryDeployment);

        // Check that the AccessManager function roles are set up
        _assertHubPeripheryAMFunctionRoles(_hubAccessManager(), hubPeripheryDeployment, true);
        assertEq(setupHubPeriphery.callsLength(), 7);
    }

    function testScript_SetupHubPeriphery_SkipAMSetup() public {
        _forkHubChain();

        HubPeriphery memory hubPeripheryDeployment = _deployHubPeriphery();

        setupHubPeriphery = new SetupHubPeriphery();
        setupHubPeriphery.setFilenames(_hubTestFilename(), _hubTestFilename());
        setupHubPeriphery.setSkipAMSetup(true);
        setupHubPeriphery.run();

        // Check that HubPeripheryRegistry is correctly set up
        _assertHubPeripheryRegistrySetup(hubPeripheryDeployment);

        // Check that no function role is set, so every function is restricted to ADMIN_ROLE
        _assertHubPeripheryAMFunctionRoles(_hubAccessManager(), hubPeripheryDeployment, false);
        assertEq(setupHubPeriphery.callsLength(), 6);
    }

    function testScript_SetupHubPeriphery_ViewMode() public {
        _forkHubChain();

        HubPeriphery memory hubPeripheryDeployment = _deployHubPeriphery();
        AccessManagerUpgradeable accessManager = _hubAccessManager();

        // View mode: the calls are logged, the registry and the AccessManager are never called
        setupHubPeriphery = new SetupHubPeriphery();
        setupHubPeriphery.setFilenames(_hubTestFilename(), _hubTestFilename());
        setupHubPeriphery.setViewMode(true);

        vm.expectCall(
            address(hubPeripheryDeployment.hubPeripheryRegistry),
            abi.encodeWithSelector(IHubPeripheryRegistry.setPeripheryFactory.selector),
            0
        );
        vm.expectCall(address(accessManager), abi.encodeWithSelector(IAccessManager.setTargetFunctionRole.selector), 0);
        setupHubPeriphery.run();

        assertEq(hubPeripheryDeployment.hubPeripheryRegistry.peripheryFactory(), address(0));
        _assertHubPeripheryAMFunctionRoles(accessManager, hubPeripheryDeployment, false);
        assertEq(setupHubPeriphery.callsLength(), 21);
    }

    function testScript_DeploySpokePeriphery() public {
        vm.createSelectFork({urlOrAlias: getChain(BASE_CHAIN_ID).chainAlias});

        // Periphery deployment
        deploySpokePeriphery = new DeploySpokePeriphery();
        deploySpokePeriphery.setFilenames(_spokeTestFilename(), "");
        deploySpokePeriphery.run();

        FlashloanAggregator deployment = deploySpokePeriphery.deployment();

        // Check that FlashloanAggregator is correctly set up
        FlashloanProviders memory flProviders =
            parseFlashloanProviders(deploySpokePeriphery.inputJson(), ".flashloanProviders");
        assertEq(address(deployment.balancerV2Pool()), flProviders.balancerV2Pool);
        assertEq(address(deployment.balancerV3Pool()), flProviders.balancerV3Pool);
        assertEq(address(deployment.morphoPool()), flProviders.morphoPool);
        assertEq(address(deployment.dssFlash()), flProviders.dssFlash);
        assertEq(address(deployment.aaveV3AddressProvider()), flProviders.aaveV3AddressProvider);
        assertEq(address(deployment.dai()), flProviders.dai);

        // Check that the aggregator is discriminated by the hub chain id of the main instance
        assertEq(
            address(deployment),
            _computeCreateXAddress(
                "", _instanceSalt(FLASHLOAN_AGGREGATOR_SALT_DOMAIN, ETHEREUM_CHAIN_ID), _broadcaster()
            )
        );

        // Check that the deployment matches the committed record
        assertEq(
            vm.parseJsonAddress(_record("spoke-peripheries", _spokeTestFilename()), ".FlashloanAggregator"),
            address(deployment)
        );
    }

    function testScript_DeploySpokePeriphery_ForeignInstance() public {
        _forkHubChain();

        // Main instance: the hub periphery of the Ethereum hub, its aggregator holding the plain salt domain
        HubPeriphery memory hubPeripheryDeployment = _deployHubPeriphery();
        assertEq(
            address(hubPeripheryDeployment.flashloanAggregator),
            _computeCreateXAddress("", FLASHLOAN_AGGREGATOR_SALT_DOMAIN, _broadcaster())
        );

        // Foreign instance: Ethereum also hosts a spoke core of the Base hub
        SpokeCore memory foreignCore = _deployForeignSpokeCore(true);

        // Spoke periphery of the foreign instance
        deploySpokePeriphery = new DeploySpokePeriphery();
        deploySpokePeriphery.setFilenames(_foreignSpokeTestFilename(), "");
        deploySpokePeriphery.run();

        FlashloanAggregator deployment = deploySpokePeriphery.deployment();

        // Check that the aggregator is bound to the foreign caliber factory
        assertEq(deployment.caliberFactory(), address(foreignCore.spokeCoreFactory));

        // Check that it is discriminated by the hub chain id of its instance, leaving the hub aggregator in place
        assertEq(
            address(deployment),
            _computeCreateXAddress("", _instanceSalt(FLASHLOAN_AGGREGATOR_SALT_DOMAIN, BASE_CHAIN_ID), _broadcaster())
        );
        assertNotEq(address(deployment), address(hubPeripheryDeployment.flashloanAggregator));
        assertEq(
            hubPeripheryDeployment.flashloanAggregator.caliberFactory(),
            ICoreRegistry(vm.parseJsonAddress(deployHubPeriphery.inputJson(), ".hubCoreRegistry")).coreFactory()
        );

        // Check that the deployment matches the committed record
        assertEq(
            vm.parseJsonAddress(_record("spoke-peripheries", _foreignSpokeTestFilename()), ".FlashloanAggregator"),
            address(deployment)
        );
    }

    /// forge-config: default.allow_internal_expect_revert = true
    function test_DeploySpokePeriphery_RevertWhen_CaliberMailboxBeaconNotSet() public {
        _forkHubChain();

        // The spoke core is not wired yet, so its hub chain id cannot be read
        SpokeCore memory foreignCore = _deployForeignSpokeCore(false);

        FlashloanProviders memory flProviders;

        vm.expectRevert(bytes("Base: spoke CaliberMailboxBeacon not set"));
        Base.deploySpokePeriphery(address(foreignCore.spokeCoreRegistry), flProviders);
    }

    function testScript_DeploySecurityModule() public {
        _forkHubChain();

        HubPeriphery memory hubPeripheryDeployment = _deployAndSetupHubPeriphery();

        // Security module deployment
        deploySecurityModule = new DeploySecurityModule();
        deploySecurityModule.setParams(address(hubPeripheryDeployment.hubPeripheryFactory), _hubTestFilename(), "");
        deploySecurityModule.run();

        SecurityModule securityModule = SecurityModule(deploySecurityModule.deployedInstance());
        assertTrue(hubPeripheryDeployment.hubPeripheryFactory.isSecurityModule(address(securityModule)));
        assertEq(securityModule.machineShare(), vm.parseJsonAddress(deploySecurityModule.inputJson(), ".machineShare"));
        assertEq(
            securityModule.cooldownDuration(),
            vm.parseJsonUint(deploySecurityModule.inputJson(), ".initialCooldownDuration")
        );
        assertEq(
            securityModule.maxSlashableBps(),
            vm.parseJsonUint(deploySecurityModule.inputJson(), ".initialMaxSlashableBps")
        );
        assertEq(
            securityModule.minBalanceAfterSlash(),
            vm.parseJsonUint(deploySecurityModule.inputJson(), ".initialMinBalanceAfterSlash")
        );

        // Check that the deployment matches the committed record
        assertEq(
            vm.parseJsonAddress(_record("security-modules", _hubTestFilename()), ".SecurityModule"),
            address(securityModule)
        );
    }

    function testScript_DeploySecurityModule_ViewMode() public {
        _forkHubChain();

        HubPeriphery memory hubPeripheryDeployment = _deployAndSetupHubPeriphery();

        // View mode: the calldata is logged, the factory is never called and nothing is deployed
        deploySecurityModule = new DeploySecurityModule();
        deploySecurityModule.setParams(address(hubPeripheryDeployment.hubPeripheryFactory), _hubTestFilename(), "");
        deploySecurityModule.setViewMode(true);

        vm.expectCall(
            address(hubPeripheryDeployment.hubPeripheryFactory),
            abi.encodeWithSelector(IHubPeripheryFactory.createSecurityModule.selector),
            0
        );
        deploySecurityModule.run();

        assertEq(deploySecurityModule.deployedInstance(), address(0));
    }

    function testScript_DeployDirectDepositor() public {
        _forkHubChain();

        HubPeriphery memory hubPeripheryDeployment = _deployAndSetupHubPeriphery();

        // Depositor deployment
        deployDirectDepositor = new DeployDirectDepositor();
        deployDirectDepositor.setParams(address(hubPeripheryDeployment.hubPeripheryFactory), _hubTestFilename(), "");
        deployDirectDepositor.setImplemId(_implemId(".directDepositorImplemId"));
        deployDirectDepositor.run();

        DirectDepositor directDepositor = DirectDepositor(deployDirectDepositor.deployedInstance());
        assertTrue(hubPeripheryDeployment.hubPeripheryFactory.isDepositor(address(directDepositor)));
        assertEq(
            directDepositor.isWhitelistEnabled(),
            vm.parseJsonBool(deployDirectDepositor.inputJson(), ".whitelistStatus")
        );

        // Check that the deployment matches the committed record
        assertEq(
            vm.parseJsonAddress(_record("depositors/direct-depositors", _hubTestFilename()), ".DirectDepositor"),
            address(directDepositor)
        );
    }

    function testScript_DeployAsyncRedeemer() public {
        _forkHubChain();

        HubPeriphery memory hubPeripheryDeployment = _deployAndSetupHubPeriphery();

        // Redeemer deployment
        deployAsyncRedeemer = new DeployAsyncRedeemer();
        deployAsyncRedeemer.setParams(address(hubPeripheryDeployment.hubPeripheryFactory), _hubTestFilename(), "");
        deployAsyncRedeemer.setImplemId(_implemId(".asyncRedeemerImplemId"));
        deployAsyncRedeemer.run();

        AsyncRedeemer asyncRedeemer = AsyncRedeemer(deployAsyncRedeemer.deployedInstance());
        assertTrue(hubPeripheryDeployment.hubPeripheryFactory.isRedeemer(address(asyncRedeemer)));
        assertEq(
            asyncRedeemer.finalizationDelay(), vm.parseJsonUint(deployAsyncRedeemer.inputJson(), ".finalizationDelay")
        );
        assertEq(asyncRedeemer.minRedeemAmount(), vm.parseJsonUint(deployAsyncRedeemer.inputJson(), ".minRedeemAmount"));
        assertEq(
            asyncRedeemer.isWhitelistEnabled(), vm.parseJsonBool(deployAsyncRedeemer.inputJson(), ".whitelistStatus")
        );

        // Check that the deployment matches the committed record
        assertEq(
            vm.parseJsonAddress(_record("redeemers/async-redeemers", _hubTestFilename()), ".AsyncRedeemer"),
            address(asyncRedeemer)
        );
    }

    function testScript_DeployAsyncRedeemerFee() public {
        _forkHubChain();

        HubPeriphery memory hubPeripheryDeployment = _deployAndSetupHubPeriphery();

        // Redeemer deployment
        deployAsyncRedeemerFee = new DeployAsyncRedeemerFee();
        deployAsyncRedeemerFee.setParams(address(hubPeripheryDeployment.hubPeripheryFactory), _hubTestFilename(), "");
        deployAsyncRedeemerFee.setImplemId(_implemId(".asyncRedeemerFeeImplemId"));
        deployAsyncRedeemerFee.run();

        AsyncRedeemerFee asyncRedeemerFee = AsyncRedeemerFee(deployAsyncRedeemerFee.deployedInstance());
        assertTrue(hubPeripheryDeployment.hubPeripheryFactory.isRedeemer(address(asyncRedeemerFee)));
        assertEq(
            asyncRedeemerFee.finalizationDelay(),
            vm.parseJsonUint(deployAsyncRedeemerFee.inputJson(), ".finalizationDelay")
        );
        assertEq(
            asyncRedeemerFee.minRedeemAmount(), vm.parseJsonUint(deployAsyncRedeemerFee.inputJson(), ".minRedeemAmount")
        );
        assertEq(
            asyncRedeemerFee.isWhitelistEnabled(),
            vm.parseJsonBool(deployAsyncRedeemerFee.inputJson(), ".whitelistStatus")
        );
        assertEq(
            asyncRedeemerFee.redeemFeeRate(), vm.parseJsonUint(deployAsyncRedeemerFee.inputJson(), ".redeemFeeRate")
        );
        assertEq(
            asyncRedeemerFee.maxRedeemFeeRate(),
            vm.parseJsonUint(deployAsyncRedeemerFee.inputJson(), ".maxRedeemFeeRate")
        );

        // Check that the deployment matches the committed record
        assertEq(
            vm.parseJsonAddress(_record("redeemers/async-redeemer-fees", _hubTestFilename()), ".AsyncRedeemerFee"),
            address(asyncRedeemerFee)
        );
    }

    function testScript_DeployWatermarkFeeManager() public {
        _forkHubChain();

        HubPeriphery memory hubPeripheryDeployment = _deployAndSetupHubPeriphery();

        // FeeManager deployment
        deployWatermarkFeeManager = new DeployWatermarkFeeManager();
        deployWatermarkFeeManager.setParams(address(hubPeripheryDeployment.hubPeripheryFactory), _hubTestFilename(), "");
        deployWatermarkFeeManager.setImplemId(_implemId(".watermarkFeeManagerImplemId"));
        deployWatermarkFeeManager.run();

        WatermarkFeeManager watermarkFeeManager = WatermarkFeeManager(deployWatermarkFeeManager.deployedInstance());
        assertTrue(hubPeripheryDeployment.hubPeripheryFactory.isFeeManager(address(watermarkFeeManager)));
        assertEq(
            watermarkFeeManager.mgmtFeeRatePerSecond(),
            vm.parseJsonUint(
                deployWatermarkFeeManager.inputJson(), ".watermarkFeeManagerInitParams.initialMgmtFeeRatePerSecond"
            )
        );
        assertEq(
            watermarkFeeManager.smFeeRatePerSecond(),
            vm.parseJsonUint(
                deployWatermarkFeeManager.inputJson(), ".watermarkFeeManagerInitParams.initialSmFeeRatePerSecond"
            )
        );
        assertEq(
            watermarkFeeManager.perfFeeRate(),
            vm.parseJsonUint(deployWatermarkFeeManager.inputJson(), ".watermarkFeeManagerInitParams.initialPerfFeeRate")
        );

        uint256[] memory splitBps = vm.parseJsonUintArray(
            deployWatermarkFeeManager.inputJson(), ".watermarkFeeManagerInitParams.initialMgmtFeeSplitBps"
        );
        assertEq(watermarkFeeManager.mgmtFeeSplitBps().length, splitBps.length);
        for (uint256 i; i < splitBps.length; ++i) {
            assertEq(watermarkFeeManager.mgmtFeeSplitBps()[i], splitBps[i]);
        }

        address[] memory feeReceivers = vm.parseJsonAddressArray(
            deployWatermarkFeeManager.inputJson(), ".watermarkFeeManagerInitParams.initialMgmtFeeReceivers"
        );
        assertEq(watermarkFeeManager.mgmtFeeReceivers().length, feeReceivers.length);
        for (uint256 i; i < feeReceivers.length; ++i) {
            assertEq(watermarkFeeManager.mgmtFeeReceivers()[i], feeReceivers[i]);
        }

        splitBps = vm.parseJsonUintArray(
            deployWatermarkFeeManager.inputJson(), ".watermarkFeeManagerInitParams.initialPerfFeeSplitBps"
        );
        assertEq(watermarkFeeManager.perfFeeSplitBps().length, splitBps.length);
        for (uint256 i; i < splitBps.length; ++i) {
            assertEq(watermarkFeeManager.perfFeeSplitBps()[i], splitBps[i]);
        }

        feeReceivers = vm.parseJsonAddressArray(
            deployWatermarkFeeManager.inputJson(), ".watermarkFeeManagerInitParams.initialPerfFeeReceivers"
        );
        assertEq(watermarkFeeManager.perfFeeReceivers().length, feeReceivers.length);
        for (uint256 i; i < feeReceivers.length; ++i) {
            assertEq(watermarkFeeManager.perfFeeReceivers()[i], feeReceivers[i]);
        }

        // Check that the deployment matches the committed record
        assertEq(
            vm.parseJsonAddress(
                _record("fee-managers/watermark-fee-managers", _hubTestFilename()), ".WatermarkFeeManager"
            ),
            address(watermarkFeeManager)
        );
    }

    /// @dev Forks the hub chain and grants ADMIN_ROLE on the live AccessManager, which the test hub periphery is bound
    ///      to, to the address the scripts broadcast from. The setup and instance scripts call restricted functions,
    ///      all defaulting to ADMIN_ROLE until `SetupHubPeriphery` sets the function roles.
    function _forkHubChain() internal {
        vm.createSelectFork({urlOrAlias: getChain(ETHEREUM_CHAIN_ID).chainAlias});

        AccessManagerUpgradeable accessManager = _hubAccessManager();
        uint64 adminRole = accessManager.ADMIN_ROLE();

        (,, address broadcaster) = vm.readCallers();

        vm.prank(LIVE_AM_ADMIN);
        accessManager.grantRole(adminRole, broadcaster, 0);
    }

    function _hubTestFilename() internal returns (string memory) {
        return string.concat(getChain(ETHEREUM_CHAIN_ID).name, "-Test.json");
    }

    function _spokeTestFilename() internal returns (string memory) {
        return string.concat(getChain(BASE_CHAIN_ID).name, "-Test.json");
    }

    /// @dev Spoke periphery of the Base hub instance, on Ethereum.
    function _foreignSpokeTestFilename() internal returns (string memory) {
        return string.concat("BaseHub-", getChain(ETHEREUM_CHAIN_ID).name, "-Test.json");
    }

    function _broadcaster() internal view returns (address broadcaster) {
        (,, broadcaster) = vm.readCallers();
    }

    /// @dev Through CreateX from the broadcaster, an occupied CREATE2 slot (implementations) being reused.
    function _deployCode(bytes memory bytecode, bytes32 salt) internal override returns (address deployed) {
        deployed = _computeCreateXAddress(bytecode, salt, _broadcaster());

        if (salt == 0 && deployed.code.length != 0) {
            return deployed;
        }

        assertEq(_deployCodeCreateX(bytecode, salt, _broadcaster()), deployed);
    }

    /// @dev Spoke core of the Base hub instance on Ethereum, sharing the chain-scoped contracts of the live main hub
    ///      core, and wired with what the spoke periphery reads: its factory and, unless `wireCaliberMailboxBeacon`
    ///      is false, its CaliberMailbox beacon. The broadcaster holds ADMIN_ROLE on the shared AccessManager, see
    ///      `_forkHubChain`.
    function _deployForeignSpokeCore(bool wireCaliberMailboxBeacon) internal returns (SpokeCore memory core) {
        address mainRegistry = vm.parseJsonAddress(
            vm.readFile(string.concat(vm.projectRoot(), "/script/deploy/inputs/hub-peripheries/", _hubTestFilename())),
            ".hubCoreRegistry"
        );
        BridgeData[] memory noBridges;

        vm.startBroadcast();

        core = deployForeignSpokeCore(readSharedCore(mainRegistry, noBridges), BASE_CHAIN_ID);
        core.spokeCoreRegistry.setCoreFactory(address(core.spokeCoreFactory));
        if (wireCaliberMailboxBeacon) {
            core.spokeCoreRegistry.setCaliberMailboxBeacon(address(core.caliberMailboxBeacon));
        }

        vm.stopBroadcast();

        // The foreign spoke periphery fixture names this registry
        string memory foreignSpokeInputJson = vm.readFile(
            string.concat(vm.projectRoot(), "/script/deploy/inputs/spoke-peripheries/", _foreignSpokeTestFilename())
        );
        assertEq(address(core.spokeCoreRegistry), vm.parseJsonAddress(foreignSpokeInputJson, ".spokeCoreRegistry"));
    }

    /// @dev An implementation id of the hub test implementation ids file.
    function _implemId(string memory key) internal returns (uint16) {
        string memory implemIdsJson =
            vm.readFile(string.concat(vm.projectRoot(), "/script/deploy/inputs/implem-ids/", _hubTestFilename()));
        return uint16(vm.parseJsonUint(implemIdsJson, key));
    }

    /// @dev Deploys the hub periphery. The setup and instance scripts read the committed hub periphery record.
    function _deployHubPeriphery() internal returns (HubPeriphery memory) {
        deployHubPeriphery = new DeployHubPeriphery();
        deployHubPeriphery.setFilenames(_hubTestFilename(), "");
        deployHubPeriphery.run();

        return deployHubPeriphery.deployment();
    }

    /// @dev Staging setup: the instance scripts need the component beacons registered, and the factory functions left
    ///      restricted to ADMIN_ROLE, which the broadcaster holds, see `_forkHubChain`.
    function _deployAndSetupHubPeriphery() internal returns (HubPeriphery memory hubPeripheryDeployment) {
        hubPeripheryDeployment = _deployHubPeriphery();

        setupHubPeriphery = new SetupHubPeriphery();
        setupHubPeriphery.setFilenames(_hubTestFilename(), _hubTestFilename());
        setupHubPeriphery.setSkipAMSetup(true);
        setupHubPeriphery.run();
    }

    /// @dev The live AccessManager the test hub periphery is bound to.
    function _hubAccessManager() internal returns (AccessManagerUpgradeable) {
        string memory inputJson =
            vm.readFile(string.concat(vm.projectRoot(), "/script/deploy/inputs/hub-peripheries/", _hubTestFilename()));
        return AccessManagerUpgradeable(vm.parseJsonAddress(inputJson, ".accessManager"));
    }

    /// @dev The registry holds the periphery factory, the security module beacon and the component beacons under the
    ///      implementation ids of the hub test implementation ids file.
    function _assertHubPeripheryRegistrySetup(HubPeriphery memory deployment) internal {
        IHubPeripheryRegistry registry = deployment.hubPeripheryRegistry;
        assertEq(registry.peripheryFactory(), address(deployment.hubPeripheryFactory));
        assertEq(registry.securityModuleBeacon(), address(deployment.securityModuleBeacon));
        assertEq(
            registry.depositorBeacon(_implemId(".directDepositorImplemId")), address(deployment.directDepositorBeacon)
        );
        assertEq(registry.redeemerBeacon(_implemId(".asyncRedeemerImplemId")), address(deployment.asyncRedeemerBeacon));
        assertEq(
            registry.redeemerBeacon(_implemId(".asyncRedeemerFeeImplemId")), address(deployment.asyncRedeemerFeeBeacon)
        );
        assertEq(
            registry.feeManagerBeacon(_implemId(".watermarkFeeManagerImplemId")),
            address(deployment.watermarkFeeManagerBeacon)
        );
    }

    /// @dev Function roles of a hub periphery: every listed one, plus spot checks independent of the list. Without
    ///      AccessManager setup, every function is restricted to ADMIN_ROLE.
    function _assertHubPeripheryAMFunctionRoles(
        AccessManagerUpgradeable accessManager,
        HubPeriphery memory deployment,
        bool amSetup
    ) internal view {
        uint64 adminRole = accessManager.ADMIN_ROLE();

        AMFunctionRole[] memory functionRoles = hubPeripheryAMFunctionRoles(deployment);
        for (uint256 i; i < functionRoles.length; ++i) {
            for (uint256 j; j < functionRoles[i].selectors.length; ++j) {
                assertEq(
                    accessManager.getTargetFunctionRole(functionRoles[i].target, functionRoles[i].selectors[j]),
                    amSetup ? functionRoles[i].roleId : adminRole
                );
            }
        }

        uint64 upgradeRole = amSetup ? Roles.INFRA_UPGRADE_ROLE : adminRole;
        uint64 configRole = amSetup ? Roles.INFRA_CONFIG_ROLE : adminRole;
        assertEq(
            accessManager.getTargetFunctionRole(
                getProxyAdmin(address(deployment.hubPeripheryRegistry)), ProxyAdmin.upgradeAndCall.selector
            ),
            upgradeRole
        );
        assertEq(
            accessManager.getTargetFunctionRole(
                address(deployment.directDepositorBeacon), UpgradeableBeacon.upgradeTo.selector
            ),
            upgradeRole
        );
        assertEq(
            accessManager.getTargetFunctionRole(
                address(deployment.hubPeripheryRegistry), IHubPeripheryRegistry.setDepositorBeacon.selector
            ),
            upgradeRole
        );
        assertEq(
            accessManager.getTargetFunctionRole(
                address(deployment.hubPeripheryFactory), IHubPeripheryFactory.createDepositor.selector
            ),
            amSetup ? Roles.STRATEGY_DEPLOYMENT_ROLE : adminRole
        );
        assertEq(
            accessManager.getTargetFunctionRole(
                address(deployment.metaMorphoOracleFactory), IMetaMorphoOracleFactory.createMetaMorphoOracle.selector
            ),
            configRole
        );
        assertEq(
            accessManager.getTargetFunctionRole(
                address(deployment.machineShareOracleFactory),
                IMachineShareOracleFactory.setMachineShareOracleBeacon.selector
            ),
            upgradeRole
        );
        assertEq(
            accessManager.getTargetFunctionRole(
                address(deployment.machineShareOracleFactory),
                IMachineShareOracleFactory.createMachineShareOracle.selector
            ),
            configRole
        );
    }

    /// @dev A committed test record under `outputs/`. Test deployments are deterministic, so they match the records
    ///      without rewriting them. A failing comparison means the record must be regenerated, by running the
    ///      script with that output filename.
    function _record(string memory dir, string memory filename) internal view returns (string memory) {
        return vm.readFile(string.concat(vm.projectRoot(), "/script/deploy/outputs/", dir, "/", filename));
    }
}
