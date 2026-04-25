// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {VotingMath} from "./libraries/VotingMath.sol";

interface IERC20Votes {
    function getPastVotes(address account, uint256 timepoint) external view returns (uint256);
    function getPastTotalSupply(uint256 timepoint) external view returns (uint256);
    function delegates(address account) external view returns (address);
    function delegate(address delegatee) external;
}

interface IERC721Enumerable {
    function balanceOf(address owner) external view returns (uint256);
}

/// @title GovernorVotes
/// @notice Voting weight: ERC-20Votes checkpoint balance + NFT count * multiplier.
///         Supports quadratic mode and delegation tracking.
abstract contract GovernorVotes {
    using VotingMath for uint256;

    IERC20Votes public immutable token;
    IERC721Enumerable public immutable nftToken;

    /// @dev NFT multiplier in raw token units (e.g. 100e18 = each NFT = 100 tokens).
    uint256 public immutable NFT_MULTIPLIER;

    /// @dev If true, voting weight = sqrt(tokenBalance) instead of tokenBalance.
    bool public immutable QUADRATIC_VOTING;

    constructor(address _token, address _nftToken, uint256 _nftMultiplier, bool _quadratic) {
        token = IERC20Votes(_token);
        nftToken = IERC721Enumerable(_nftToken);
        NFT_MULTIPLIER = _nftMultiplier;
        QUADRATIC_VOTING = _quadratic;
    }

    /// @notice Returns voting weight for an account at a historical block.
    function getVotes(address account, uint256 timepoint) public view returns (uint256) {
        uint256 tokenVotes = token.getPastVotes(account, timepoint);
        uint256 nftCount = address(nftToken) != address(0) ? nftToken.balanceOf(account) : 0;
        return VotingMath.combinedWeight(tokenVotes, nftCount, NFT_MULTIPLIER, QUADRATIC_VOTING);
    }

    /// @notice Total token supply at timepoint — used for quorum and threshold calculations.
    function getPastTotalSupply(uint256 timepoint) public view returns (uint256) {
        return token.getPastTotalSupply(timepoint);
    }
}
