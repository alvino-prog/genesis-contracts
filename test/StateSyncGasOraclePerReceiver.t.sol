pragma solidity 0.8.28;

import "../lib/forge-std/src/Test.sol";

import {OwnableUpgradeable} from "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import {ERC1967Utils} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Utils.sol";
import {ProxyAdmin} from "@openzeppelin/contracts/proxy/transparent/ProxyAdmin.sol";
import {
  ITransparentUpgradeableProxy,
  TransparentUpgradeableProxy
} from "@openzeppelin/contracts/proxy/transparent/TransparentUpgradeableProxy.sol";

import {StateSyncGasOracle} from "contracts/oracle/StateSyncGasOracle.sol";

/// @notice Per-receiver overrides for StateSyncGasOracle (v2).
/// @dev Split from StateSyncGasOracleTest to keep the review diff small; folds
///      into that file if maintainers prefer.
contract StateSyncGasOraclePerReceiverTest is Test {
  event GasLimitSet(uint256 gasLimit);
  event ReceiverGasLimitSet(address indexed receiver, uint256 gasLimit);

  address internal governance = makeAddr("governance");

  // FxChild on Polygon PoS, the receiver of the failing Aave governance messages (bor#2539).
  address internal constant FX_CHILD = 0x8397259c983751DAf40400790063935a11afa28a;

  uint256 internal constant GAS_LIMIT = 160_000;
  uint256 internal constant FX_CHILD_GAS_LIMIT = 500_000;

  StateSyncGasOracle internal oracle;
  ProxyAdmin internal proxyAdmin;

  function setUp() public {
    StateSyncGasOracle implementation = new StateSyncGasOracle();

    oracle = StateSyncGasOracle(
      address(
        new TransparentUpgradeableProxy(
          address(implementation),
          governance,
          abi.encodeCall(StateSyncGasOracle.initialize, (governance, GAS_LIMIT))
        )
      )
    );

    proxyAdmin = ProxyAdmin(address(uint160(uint256(vm.load(address(oracle), ERC1967Utils.ADMIN_SLOT)))));
  }

  function test_getGasLimit_NoOverrideReturnsFlatLimit(address receiver) public view {
    assertEq(oracle.getGasLimit(1, receiver, ""), GAS_LIMIT);
  }

  function test_setReceiverGasLimit() public {
    vm.expectEmit(address(oracle));
    emit ReceiverGasLimitSet(FX_CHILD, FX_CHILD_GAS_LIMIT);

    vm.prank(governance);
    oracle.setReceiverGasLimit(FX_CHILD, FX_CHILD_GAS_LIMIT);

    assertEq(oracle.receiverGasLimit(FX_CHILD), FX_CHILD_GAS_LIMIT);
    assertEq(oracle.getGasLimit(1, FX_CHILD, ""), FX_CHILD_GAS_LIMIT);
    // other receivers still get the flat limit
    assertEq(oracle.getGasLimit(1, address(0x1234), ""), GAS_LIMIT);
    // the flat limit itself is unchanged
    assertEq(oracle.gasLimit(), GAS_LIMIT);
  }

  function test_clearReceiverGasLimit() public {
    vm.prank(governance);
    oracle.setReceiverGasLimit(FX_CHILD, FX_CHILD_GAS_LIMIT);

    vm.prank(governance);
    oracle.setReceiverGasLimit(FX_CHILD, 0);

    assertEq(oracle.receiverGasLimit(FX_CHILD), 0);
    assertEq(oracle.getGasLimit(1, FX_CHILD, ""), GAS_LIMIT);
  }

  function testRevert_setReceiverGasLimit_TooHigh(uint256 gasLimit) public {
    gasLimit = bound(gasLimit, oracle.MAX_GAS_LIMIT() + 1, type(uint256).max);

    vm.expectRevert(abi.encodeWithSelector(StateSyncGasOracle.GasLimitTooHigh.selector, gasLimit));

    vm.prank(governance);
    oracle.setReceiverGasLimit(FX_CHILD, gasLimit);
  }

  function testRevert_setReceiverGasLimit_OnlyOwner(address caller) public {
    vm.assume(caller != governance && caller != address(proxyAdmin));

    vm.expectRevert(abi.encodeWithSelector(OwnableUpgradeable.OwnableUnauthorizedAccount.selector, caller));

    vm.prank(caller);
    oracle.setReceiverGasLimit(FX_CHILD, FX_CHILD_GAS_LIMIT);
  }

  function test_upgrade_PreservesFlatLimitAndEnablesOverrides() public {
    StateSyncGasOracle v2 = new StateSyncGasOracle();

    vm.prank(governance);
    proxyAdmin.upgradeAndCall(ITransparentUpgradeableProxy(address(oracle)), address(v2), "");

    assertEq(oracle.gasLimit(), GAS_LIMIT);
    assertEq(oracle.getGasLimit(1, FX_CHILD, ""), GAS_LIMIT);

    vm.prank(governance);
    oracle.setReceiverGasLimit(FX_CHILD, FX_CHILD_GAS_LIMIT);

    assertEq(oracle.getGasLimit(1, FX_CHILD, ""), FX_CHILD_GAS_LIMIT);
  }
}
