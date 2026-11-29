// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

interface IChainlinkAggregatorV3 {
    function decimals() external view returns (uint8);
    function latestRoundData() external view returns (uint80, int256, uint256, uint256, uint80);
}

/// @notice Normalizes a Chainlink USD feed for UniPerp's 1e18 price-source interface.
contract ChainlinkPriceAdapter {
    IChainlinkAggregatorV3 public immutable feed;
    uint256 public immutable maxAge;

    error InvalidFeed();
    error StalePrice();

    constructor(address feed_, uint256 maxAge_) {
        if (feed_ == address(0) || maxAge_ == 0) revert InvalidFeed();
        feed = IChainlinkAggregatorV3(feed_);
        maxAge = maxAge_;
    }

    function getPrice(address) external view returns (uint256 price, uint256 updatedAt) {
        (, int256 answer,, uint256 feedUpdatedAt,) = feed.latestRoundData();
        if (
            answer <= 0 || feedUpdatedAt == 0 || feedUpdatedAt > block.timestamp
                || block.timestamp - feedUpdatedAt > maxAge
        ) {
            revert StalePrice();
        }
        uint8 decimals_ = feed.decimals();
        if (decimals_ > 95) revert InvalidFeed();
        price = decimals_ > 18 ? uint256(answer) / 10 ** (decimals_ - 18) : uint256(answer) * 10 ** (18 - decimals_);
        if (price == 0) revert StalePrice();
        return (price, feedUpdatedAt);
    }
}
