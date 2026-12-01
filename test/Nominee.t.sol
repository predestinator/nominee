// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test, Vm} from "forge-std/Test.sol";
import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {IReactive} from "@reactive/src/interfaces/IReactive.sol";
import {AbstractPayer} from "@reactive/src/base/AbstractPayer.sol";
import {AbstractCallback} from "@reactive/src/base/AbstractCallback.sol";
import {NomineeVault} from "../src/NomineeVault.sol";
import {NomineeReactive} from "../src/NomineeReactive.sol";
import {MockSystem, MockProxy} from "./mocks/MockReactive.sol";
import {TestToken} from "./mocks/TestToken.sol";

contract NomineeTest is Test {
    address constant SYSTEM = 0x8888888888888888888888888888888888888888;
    address constant CRON_SOURCE = 0x0000000000000000000000000000000000fffFfF;
    uint256 constant CRON100 = 0xb49937fb8970e19fd46d48f7e3fb00d659deac0347f79cd7cb542f0fc1503c70;
    uint256 constant SEPOLIA = 11155111;
    uint256 constant TIMEOUT = 30 days;
    uint256 constant WARN = 3 days;

    MockSystem sys;
    MockProxy proxy;
    NomineeReactive rsc;
    NomineeVault vault;
    TestToken usdc;

    address owner = makeAddr("owner");
    address wife = makeAddr("wife");
    address son = makeAddr("son");

    function setUp() public {
        vm.warp(1_800_000_000);
        vm.etch(SYSTEM, address(new MockSystem()).code);
        sys = MockSystem(payable(SYSTEM));
        proxy = new MockProxy();

        rsc = new NomineeReactive(owner, SEPOLIA, CRON100, TIMEOUT, WARN);

        address[] memory w = new address[](2);
        w[0] = wife;
        w[1] = son;
        uint16[] memory b = new uint16[](2);
        b[0] = 6000;
        b[1] = 4000;
        vault = new NomineeVault(IPayable(payable(address(proxy))), address(rsc), owner, w, b);
        rsc.configure(address(vault));

        usdc = new TestToken();
        usdc.mint(address(vault), 1000e6);
        vm.prank(owner);
        vault.addToken(address(usdc));
        vm.deal(address(vault), 10 ether);
    }

    function _log(uint256 chainId, address origin, uint256 t0, uint256 t1, uint256 topics)
        internal
        pure
        returns (IReactive.LogRecord memory r)
    {
        r.chainId = chainId;
        r.contractAddress = origin;
        r.topic0 = t0;
        r.topic1 = t1;
        r.opCode = topics;
        r.txHash = 0xabc;
    }

    function _react(IReactive.LogRecord memory r) internal {
        vm.prank(SYSTEM);
        rsc.react(r);
    }

    function _tick() internal {
        _react(_log(block.chainid, CRON_SOURCE, CRON100, 0, 1));
    }

    function _checkInLog() internal view returns (IReactive.LogRecord memory) {
        return _log(SEPOLIA, address(vault), uint256(keccak256("CheckIn(address)")), uint256(uint160(owner)), 2);
    }

    function _transferLog(address from) internal pure returns (IReactive.LogRecord memory) {
        return _log(
            SEPOLIA, address(0xdead), uint256(keccak256("Transfer(address,address,uint256)")), uint256(uint160(from)), 3
        );
    }

    function _deliverAll() internal returns (uint256 n) {
        MockSystem.Pending[] memory p = sys.takeAll();
        for (uint256 i; i < p.length; i++) {
            assertEq(p[i].chainId, SEPOLIA);
            proxy.deliver(p[i].sender, p[i].recipient, p[i].gasLimit, p[i].payload);
        }
        return p.length;
    }

    function test_configureSubscribesFourStreams() public view {
        assertEq(sys.subCount(), 4);
        assertEq(rsc.vault(), address(vault));
    }

    function test_configureOnlyOnceAndOnlyDeployer() public {
        vm.prank(owner);
        vm.expectRevert(NomineeReactive.NotOwner.selector);
        rsc.configure(address(1));
        vm.expectRevert(NomineeReactive.AlreadyConfigured.selector);
        rsc.configure(address(1));
    }

    function test_reactOnlyFromSystem() public {
        IReactive.LogRecord memory r = _checkInLog();
        vm.expectRevert(abi.encodeWithSelector(AbstractPayer.NotAuthorized.selector, address(this), SYSTEM));
        rsc.react(r);
    }

    function test_quietTicksDoNothing() public {
        skip(10 days);
        _tick();
        assertEq(sys.pendingCount(), 0);
    }

    function test_warnOnceInsideWindow() public {
        skip(TIMEOUT - WARN + 1);
        _tick();
        _tick();
        assertEq(sys.pendingCount(), 1);
        _deliverAll();
        assertEq(vault.warnedReleaseAt(), rsc.lastSeen() + TIMEOUT);
    }

    function test_checkInResetsClock() public {
        skip(TIMEOUT - 1 hours);
        _react(_checkInLog());
        assertEq(rsc.lastSeen(), block.timestamp);
        skip(2 hours);
        _tick();
        assertEq(sys.pendingCount(), 0);
    }

    function test_ownerTokenTransferCountsAsActivity() public {
        skip(TIMEOUT - 1 hours);
        _react(_transferLog(owner));
        assertEq(rsc.lastSeen(), block.timestamp);
    }

    function test_othersTransfersIgnored() public {
        uint256 before = rsc.lastSeen();
        skip(1 days);
        _react(_transferLog(wife));
        assertEq(rsc.lastSeen(), before);
    }

    function test_otherChainIgnored() public {
        uint256 before = rsc.lastSeen();
        skip(1 days);
        IReactive.LogRecord memory r = _checkInLog();
        r.chainId = 84532;
        _react(r);
        assertEq(rsc.lastSeen(), before);
    }

    function test_releaseSplitsEthAndTokens() public {
        skip(TIMEOUT);
        _tick();
        assertEq(_deliverAll(), 1);
        assertTrue(vault.released());
        assertEq(wife.balance, 6 ether);
        assertEq(son.balance, 4 ether);
        assertEq(usdc.balanceOf(wife), 600e6);
        assertEq(usdc.balanceOf(son), 400e6);
    }

    function test_brokenTokenDoesNotBlockEth() public {
        usdc.breakIt();
        skip(TIMEOUT);
        _tick();
        _deliverAll();
        assertEq(wife.balance, 6 ether);
        assertEq(usdc.balanceOf(address(vault)), 1000e6);
    }

    function test_releaseRetriedUntilConfirmed() public {
        skip(TIMEOUT);
        _tick();
        sys.takeAll();
        skip(2 minutes);
        _tick();
        assertEq(_deliverAll(), 1);
        assertTrue(vault.released());
    }

    function test_releasedEventStopsCron() public {
        skip(TIMEOUT);
        _tick();
        _deliverAll();
        _react(_log(SEPOLIA, address(vault), uint256(keccak256("Released(uint256)")), 0, 1));
        assertTrue(rsc.done());
        assertEq(sys.activeCount(), 3);
        _tick();
        assertEq(sys.pendingCount(), 0);
    }

    function test_activityAfterReleaseSentIgnored() public {
        skip(TIMEOUT);
        _tick();
        uint256 seen = rsc.lastSeen();
        _react(_checkInLog());
        assertEq(rsc.lastSeen(), seen);
    }

    function test_callbackNeedsProxy() public {
        vm.expectRevert(abi.encodeWithSelector(AbstractPayer.NotAuthorized.selector, address(this), address(proxy)));
        vault.release(address(rsc));
    }

    function test_callbackNeedsOurReactive() public {
        bytes memory payload = abi.encodeWithSignature("release(address)", address(0));
        assertFalse(proxy.deliver(address(0xbad), address(vault), 1_000_000, payload));
        assertFalse(vault.released());
    }

    function test_releaseIsIdempotent() public {
        bytes memory payload = abi.encodeWithSignature("release(address)", address(0));
        proxy.deliver(address(rsc), address(vault), 1_000_000, payload);
        vm.deal(address(vault), 1 ether);
        proxy.deliver(address(rsc), address(vault), 1_000_000, payload);
        assertEq(address(vault).balance, 1 ether);
    }

    function test_ownerControls() public {
        vm.prank(wife);
        vm.expectRevert(NomineeVault.NotOwner.selector);
        vault.withdraw(1 ether);

        vm.prank(owner);
        vault.withdraw(1 ether);
        assertEq(owner.balance, 1 ether);

        vm.expectEmit(address(vault));
        emit NomineeVault.CheckIn(owner);
        vm.prank(owner);
        vault.checkIn();
    }

    function test_sharesMustAddUp() public {
        address[] memory w = new address[](2);
        w[0] = wife;
        w[1] = son;
        uint16[] memory b = new uint16[](2);
        b[0] = 5000;
        b[1] = 4000;
        vm.prank(owner);
        vm.expectRevert(NomineeVault.BadShares.selector);
        vault.setNominees(w, b);
    }

    function test_noOwnerActionsAfterRelease() public {
        proxy.deliver(address(rsc), address(vault), 1_000_000, abi.encodeWithSignature("release(address)", address(0)));
        vm.prank(owner);
        vm.expectRevert(NomineeVault.AlreadyReleased.selector);
        vault.checkIn();
    }

    /// Full loop driven by real emitted logs: owner checks in on the vault,
    /// then goes silent; Reactive warns, releases, and stops itself.
    function test_fullLoopFromRecordedLogs() public {
        vm.recordLogs();
        vm.prank(owner);
        vault.checkIn();
        _relay(vm.getRecordedLogs());
        assertEq(rsc.lastSeen(), block.timestamp);

        skip(TIMEOUT - WARN);
        _tick();
        vm.recordLogs();
        _deliverAll();
        Vm.Log[] memory warnLogs = vm.getRecordedLogs();
        assertEq(warnLogs[0].topics[0], NomineeVault.Warning.selector);

        skip(WARN);
        _tick();
        vm.recordLogs();
        _deliverAll();
        _relay(vm.getRecordedLogs());

        assertTrue(rsc.done());
        assertEq(wife.balance + son.balance, 10 ether);
    }

    function _relay(Vm.Log[] memory logs) internal {
        for (uint256 i; i < logs.length; i++) {
            IReactive.LogRecord memory r;
            r.chainId = SEPOLIA;
            r.contractAddress = logs[i].emitter;
            r.opCode = logs[i].topics.length;
            r.topic0 = uint256(logs[i].topics[0]);
            if (logs[i].topics.length > 1) r.topic1 = uint256(logs[i].topics[1]);
            r.data = logs[i].data;
            _react(r);
        }
    }
}
