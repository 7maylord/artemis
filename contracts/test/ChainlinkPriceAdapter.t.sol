// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;
import {Test} from "forge-std/Test.sol";
import {ChainlinkPriceAdapter} from "../src/uniperp/ChainlinkPriceAdapter.sol";

contract FeedFixture {
    uint8 public decimals = 8;
    int256 public answer = 2000e8;
    uint256 public updatedAt;

    function set(int256 a, uint256 t, uint8 d) external {
        answer = a;
        updatedAt = t;
        decimals = d;
    }

    function latestRoundData() external view returns (uint80, int256, uint256, uint256, uint80) {
        return (1, answer, updatedAt, updatedAt, 1);
    }
}

contract ChainlinkPriceAdapterTest is Test {
    FeedFixture feed;
    ChainlinkPriceAdapter adapter;

    function setUp() public {
        vm.warp(1000000);
        feed = new FeedFixture();
        adapter = new ChainlinkPriceAdapter(address(feed), 86400);
    }

    function test_exactFreshnessBoundary() public {
        feed.set(2000e8, block.timestamp - 86400, 8);
        (uint256 price, uint256 observed) = adapter.getPrice(address(0));
        assertEq(price, 2000e18);
        assertEq(observed, block.timestamp - 86400);
        vm.warp(block.timestamp + 1);
        vm.expectRevert(ChainlinkPriceAdapter.StalePrice.selector);
        adapter.getPrice(address(0));
    }

    function test_zeroNegativeAndFutureRejected() public {
        feed.set(0, block.timestamp, 8);
        vm.expectRevert(ChainlinkPriceAdapter.StalePrice.selector);
        adapter.getPrice(address(0));
        feed.set(-1, block.timestamp, 8);
        vm.expectRevert(ChainlinkPriceAdapter.StalePrice.selector);
        adapter.getPrice(address(0));
        feed.set(2000e8, block.timestamp + 1, 8);
        vm.expectRevert(ChainlinkPriceAdapter.StalePrice.selector);
        adapter.getPrice(address(0));
        feed.set(2000e8, 0, 8);
        vm.expectRevert(ChainlinkPriceAdapter.StalePrice.selector);
        adapter.getPrice(address(0));
    }

    function test_decimalNormalization() public {
        for (uint8 d = 6; d <= 20; ++d) {
            feed.set(int256(2000 * 10 ** uint256(d)), block.timestamp, d);
            (uint256 price,) = adapter.getPrice(address(0));
            assertEq(price, 2000e18);
        }
    }

    function test_zeroNormalizedPriceRejected() public {
        feed.set(1, block.timestamp, 20);
        vm.expectRevert(ChainlinkPriceAdapter.StalePrice.selector);
        adapter.getPrice(address(0));
    }
}
