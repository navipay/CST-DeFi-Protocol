// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";

interface ITradeRestriction {
    function checkAndGetTax(address from, address to, uint256 amount) external view returns (uint256 taxBps);
    function taxWallet() external view returns (address);
}

contract CSTToken is ERC20, Ownable {
    uint256 public constant TOTAL_SUPPLY      = 100_000_000 * 1e18;
    uint256 public constant COMPANY_ALLOC     =  10_000_000 * 1e18;
    uint256 public constant TEAM_ALLOC        =   5_000_000 * 1e18;
    uint256 public constant AIRDROP_ALLOC     =   5_000_000 * 1e18;

    mapping(address => bool) public isMinter;
    address public tradeRestriction;
    
    bool public bypassRestriction;

    event MinterSet(address indexed account, bool status);
    event TradeRestrictionSet(address indexed restriction);
    event BypassRestrictionToggled(bool status);

    constructor(
        address company,
        address team,
        address airdrop
    ) ERC20("CST Token", "CST") Ownable(msg.sender) {
        require(company != address(0) && team != address(0) && airdrop != address(0), "CST: zero addr");
        _mint(company, COMPANY_ALLOC);
        _mint(team,    TEAM_ALLOC);
        _mint(airdrop, AIRDROP_ALLOC);
    }

    function setMinter(address account, bool status) external onlyOwner {
        isMinter[account] = status;
        emit MinterSet(account, status);
    }

    function setTradeRestriction(address restriction) external onlyOwner {
        tradeRestriction = restriction;
        emit TradeRestrictionSet(restriction);
    }

    function toggleBypassRestriction(bool status) external onlyOwner {
        bypassRestriction = status;
        emit BypassRestrictionToggled(status);
    }

    function mint(address to, uint256 amount) external {
        require(isMinter[msg.sender], "CST: not minter");
        require(totalSupply() + amount <= TOTAL_SUPPLY, "CST: cap exceeded");
        _mint(to, amount);
    }

    function _update(address from, address to, uint256 amount) internal override {
        if (!bypassRestriction && tradeRestriction != address(0) && from != address(0) && to != address(0)) {
            uint256 taxBps = ITradeRestriction(tradeRestriction).checkAndGetTax(from, to, amount);
            
            if (taxBps > 0) {
                uint256 taxAmount = (amount * taxBps) / 10000;
                uint256 sendAmount = amount - taxAmount;
                address taxRecipient = ITradeRestriction(tradeRestriction).taxWallet();
                
                super._update(from, taxRecipient, taxAmount);
                super._update(from, to, sendAmount);
                return;
            }
        }
        super._update(from, to, amount);
    }
}