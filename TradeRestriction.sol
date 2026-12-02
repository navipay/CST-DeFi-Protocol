// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";

interface IPhaseController {
    function getSellTaxBps(uint256 currentPrice) external view returns (uint256);
}

interface ILiquidityManagerOracle {
    function getSpotPrice() external view returns (uint256);
}

contract TradeRestriction is Ownable {
    address public phaseController;
    address public lpPair;               
    address public lpManager; 
    address public taxWallet;
    address public cstToken;

    uint8 public currentPhase = 1;
    mapping(address => bool) public isWhitelisted;

    uint256 public maxSellAmount = 50_000 * 1e18; 

    event PhaseUpdated(uint8 phase);
    event Whitelisted(address indexed account, bool status);
    event MaxSellAmountUpdated(uint256 newAmount);
    event LpConfigUpdated(address lpPair, address lpManager);

    constructor(
        address _phaseController,
        address _taxWallet
    ) Ownable(msg.sender) {
        phaseController = _phaseController;
        require(_taxWallet != address(0), "TR: zero address");
        taxWallet = _taxWallet;
    }

    function checkAndGetTax(address from, address to, uint256 amount) external view returns (uint256) {
        require(msg.sender == cstToken, "TR: only CST token");
        
        if (isWhitelisted[from] || isWhitelisted[to]) return 0;

        bool isSell = (to == lpPair);
        bool isBuy  = (from == lpPair);

        if (currentPhase == 1) {
            require(!isSell && !isBuy, "TR: trading locked in Phase 1");
            return 0;
        }

        if (currentPhase == 3) return 0;

        if (isSell) {
            require(amount <= maxSellAmount, "TR: exceeds Phase 2 max sell cap");
            
            uint256 currentPrice = 0;
            if (lpManager != address(0)) {
                currentPrice = ILiquidityManagerOracle(lpManager).getSpotPrice();
            }
            return IPhaseController(phaseController).getSellTaxBps(currentPrice);
        }

        return 0; 
    }

    function setCSTToken(address _cstToken) external onlyOwner { cstToken = _cstToken; }
    function setTaxWallet(address _wallet) external onlyOwner { require(_wallet != address(0), "TR: zero address"); taxWallet = _wallet; }
    function setMaxSellAmount(uint256 _amount) external onlyOwner { maxSellAmount = _amount; emit MaxSellAmountUpdated(_amount); }
    function setWhitelisted(address account, bool status) external onlyOwner { isWhitelisted[account] = status; emit Whitelisted(account, status); }

    // 💡 核心改动：允许 PhaseController 直接一键注入 LP 配置
    function setLpConfig(address _lpPair, address _lpManager) external {
        require(msg.sender == owner() || msg.sender == phaseController, "TR: unauthorized");
        lpPair = _lpPair;
        lpManager = _lpManager;
        emit LpConfigUpdated(_lpPair, _lpManager);
    }

    function onPhaseChange(uint8 newPhase) external {
        require(msg.sender == phaseController, "TR: not phase controller");
        currentPhase = newPhase;
        emit PhaseUpdated(newPhase);
    }
}