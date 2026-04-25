// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ITimelock} from "./interfaces/ITimelock.sol";

/// @title Timelock
/// @notice 2-day default delay timelock. Governor is proposer + executor.
///         Guardian has a separate cancel role exercised through VetoGuardian.
contract Timelock is ITimelock {
    bytes32 public constant PROPOSER_ROLE = keccak256("PROPOSER_ROLE");
    bytes32 public constant EXECUTOR_ROLE = keccak256("EXECUTOR_ROLE");
    bytes32 public constant CANCELLER_ROLE = keccak256("CANCELLER_ROLE");
    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");

    uint256 internal constant _DONE_TIMESTAMP = uint256(1);

    mapping(bytes32 => uint256) private _timestamps;
    mapping(bytes32 => mapping(address => bool)) private _roles;

    uint256 private _minDelay;

    modifier onlyRole(bytes32 role) {
        require(_roles[role][msg.sender], "Timelock: access denied");
        _;
    }

    constructor(uint256 minDelay, address admin, address[] memory proposers, address[] memory executors) {
        _minDelay = minDelay;
        _roles[ADMIN_ROLE][admin] = true;
        _roles[ADMIN_ROLE][address(this)] = true;

        for (uint256 i = 0; i < proposers.length; i++) {
            _roles[PROPOSER_ROLE][proposers[i]] = true;
            _roles[CANCELLER_ROLE][proposers[i]] = true;
        }
        for (uint256 i = 0; i < executors.length; i++) {
            _roles[EXECUTOR_ROLE][executors[i]] = true;
        }
    }

    // ── Role management ────────────────────────────────────────────────────────

    function grantRole(bytes32 role, address account) external onlyRole(ADMIN_ROLE) {
        _roles[role][account] = true;
    }

    function revokeRole(bytes32 role, address account) external onlyRole(ADMIN_ROLE) {
        _roles[role][account] = false;
    }

    function hasRole(bytes32 role, address account) external view returns (bool) {
        return _roles[role][account];
    }

    // ── Scheduling ─────────────────────────────────────────────────────────────

    function schedule(
        address target,
        uint256 value,
        bytes calldata data,
        bytes32 predecessor,
        bytes32 salt,
        uint256 delay
    ) external onlyRole(PROPOSER_ROLE) {
        bytes32 id = hashOperation(target, value, data, predecessor, salt);
        _schedule(id, delay);
        emit CallScheduled(id, 0, target, value, data, predecessor, delay);
    }

    function scheduleBatch(
        address[] calldata targets,
        uint256[] calldata values,
        bytes[] calldata payloads,
        bytes32 predecessor,
        bytes32 salt,
        uint256 delay
    ) external onlyRole(PROPOSER_ROLE) {
        require(targets.length == values.length && targets.length == payloads.length, "Timelock: length mismatch");
        bytes32 id = hashOperationBatch(targets, values, payloads, predecessor, salt);
        _schedule(id, delay);
        for (uint256 i = 0; i < targets.length; i++) {
            emit CallScheduled(id, i, targets[i], values[i], payloads[i], predecessor, delay);
        }
    }

    function _schedule(bytes32 id, uint256 delay) private {
        require(!isOperation(id), "Timelock: operation already scheduled");
        require(delay >= _minDelay, "Timelock: delay below minimum");
        _timestamps[id] = block.timestamp + delay;
    }

    // ── Execution ──────────────────────────────────────────────────────────────

    function execute(
        address target,
        uint256 value,
        bytes calldata payload,
        bytes32 predecessor,
        bytes32 salt
    ) external payable onlyRole(EXECUTOR_ROLE) {
        bytes32 id = hashOperation(target, value, payload, predecessor, salt);
        _beforeCall(id, predecessor);
        _execute(target, value, payload);
        emit CallExecuted(id, 0, target, value, payload);
        _afterCall(id);
    }

    function executeBatch(
        address[] calldata targets,
        uint256[] calldata values,
        bytes[] calldata payloads,
        bytes32 predecessor,
        bytes32 salt
    ) external payable onlyRole(EXECUTOR_ROLE) {
        require(targets.length == values.length && targets.length == payloads.length, "Timelock: length mismatch");
        bytes32 id = hashOperationBatch(targets, values, payloads, predecessor, salt);
        _beforeCall(id, predecessor);
        for (uint256 i = 0; i < targets.length; i++) {
            _execute(targets[i], values[i], payloads[i]);
            emit CallExecuted(id, i, targets[i], values[i], payloads[i]);
        }
        _afterCall(id);
    }

    function _execute(address target, uint256 value, bytes calldata data) private {
        (bool success, bytes memory returndata) = target.call{value: value}(data);
        if (!success) {
            if (returndata.length > 0) {
                assembly { revert(add(32, returndata), mload(returndata)) }
            }
            revert("Timelock: underlying transaction reverted");
        }
    }

    function _beforeCall(bytes32 id, bytes32 predecessor) private view {
        require(isOperationReady(id), "Timelock: operation is not ready");
        require(predecessor == bytes32(0) || isOperationDone(predecessor), "Timelock: missing dependency");
    }

    function _afterCall(bytes32 id) private {
        require(isOperationReady(id), "Timelock: operation is not ready");
        _timestamps[id] = _DONE_TIMESTAMP;
    }

    // ── Cancellation ───────────────────────────────────────────────────────────

    function cancel(bytes32 id) external onlyRole(CANCELLER_ROLE) {
        require(isOperationPending(id), "Timelock: operation cannot be cancelled");
        delete _timestamps[id];
        emit Cancelled(id);
    }

    // ── Admin ──────────────────────────────────────────────────────────────────

    function updateDelay(uint256 newDelay) external {
        require(msg.sender == address(this), "Timelock: caller must be timelock");
        emit MinDelayChange(_minDelay, newDelay);
        _minDelay = newDelay;
    }

    // ── Views ──────────────────────────────────────────────────────────────────

    function isOperation(bytes32 id) public view returns (bool) { return _timestamps[id] > 0; }
    function isOperationPending(bytes32 id) public view returns (bool) { return _timestamps[id] > _DONE_TIMESTAMP; }
    function isOperationReady(bytes32 id) public view returns (bool) { return _timestamps[id] != 0 && _timestamps[id] <= block.timestamp && _timestamps[id] > _DONE_TIMESTAMP; }
    function isOperationDone(bytes32 id) public view returns (bool) { return _timestamps[id] == _DONE_TIMESTAMP; }
    function getTimestamp(bytes32 id) public view returns (uint256) { return _timestamps[id]; }
    function getMinDelay() public view returns (uint256) { return _minDelay; }

    function hashOperation(address target, uint256 value, bytes calldata data, bytes32 predecessor, bytes32 salt)
        public pure returns (bytes32)
    {
        return keccak256(abi.encode(target, value, data, predecessor, salt));
    }

    function hashOperationBatch(
        address[] calldata targets,
        uint256[] calldata values,
        bytes[] calldata payloads,
        bytes32 predecessor,
        bytes32 salt
    ) public pure returns (bytes32) {
        return keccak256(abi.encode(targets, values, payloads, predecessor, salt));
    }

    receive() external payable {}
}
