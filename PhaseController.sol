// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/access/Ownable.sol";

interface ITradeRestrictionPhase {
    function onPhaseChange(uint8 newPhase) external;
    function setLpConfig(address _lpPair, address _lpManager) external; // 💡 新增接口
}

contract PhaseController is Ownable {
    enum Phase { ONE, TWO, THREE }
    Phase public currentPhase;
    uint256 public phaseChangedAt;
    address public tradeRestriction;

    uint256 public launchPrice;

    uint256 public taxThreshold1 = 500;  
    uint256 public taxThreshold2 = 1000; 
    uint256 public taxThreshold3 = 2000; 

    uint256 public tax1 = 1000; 
    uint256 public tax2 = 2000; 
    uint256 public tax3 = 3000; 

    event PhaseAdvanced(Phase indexed from, Phase indexed to, uint256 timestamp);
    event LaunchPriceSet(uint256 price);
    event TaxThresholdsUpdated();

    constructor() Ownable(msg.sender) {
        currentPhase   = Phase.ONE;
        phaseChangedAt = block.timestamp;
    }

    function setTradeRestriction(address tr) external onlyOwner { tradeRestriction = tr; }

    // 💡 核心改动：开启 Phase 2 时，一键把 LP 地址和预言机地址塞进去
    function startPhaseTwo(uint256 _launchPrice, address _lpPair, address _lpManager) external onlyOwner {
        require(currentPhase == Phase.ONE, "Phase: not in P1");
        require(_launchPrice > 0, "Phase: bad price");
        require(_lpPair != address(0) && _lpManager != address(0), "Phase: zero address");
        
        currentPhase   = Phase.TWO;
        launchPrice    = _launchPrice;
        phaseChangedAt = block.timestamp;
        
        // 自动联动通知 TradeRestriction
        if (tradeRestriction != address(0)) {
            ITradeRestrictionPhase(tradeRestriction).onPhaseChange(uint8(currentPhase));
            ITradeRestrictionPhase(tradeRestriction).setLpConfig(_lpPair, _lpManager);
        }
        
        emit PhaseAdvanced(Phase.ONE, Phase.TWO, block.timestamp);
        emit LaunchPriceSet(_launchPrice);
    }

    function startPhaseThree() external onlyOwner {
        require(currentPhase == Phase.TWO, "Phase: not in P2");
        currentPhase   = Phase.THREE;
        phaseChangedAt = block.timestamp;
        if (tradeRestriction != address(0)) {
            ITradeRestrictionPhase(tradeRestriction).onPhaseChange(uint8(currentPhase));
        }
        emit PhaseAdvanced(Phase.TWO, Phase.THREE, block.timestamp);
    }

    function setTaxThresholds(
        uint256 t1, uint256 t2, uint256 t3,
        uint256 x1, uint256 x2, uint256 x3
    ) external onlyOwner {
        require(t1 < t2 && t2 < t3, "Phase: bad thresholds");
        require(x1 <= 5000 && x2 <= 5000 && x3 <= 5000, "Phase: tax too high");
        taxThreshold1 = t1; taxThreshold2 = t2; taxThreshold3 = t3;
        tax1 = x1; tax2 = x2; tax3 = x3;
        emit TaxThresholdsUpdated();
    }

    function getSellTaxBps(uint256 currentPrice) external view returns (uint256) {
        if (currentPhase != Phase.TWO) return 0;
        if (launchPrice == 0 || currentPrice >= launchPrice) return 0;

        uint256 dropBps = ((launchPrice - currentPrice) * 10000) / launchPrice;
        if (dropBps >= taxThreshold3) return tax3;
        if (dropBps >= taxThreshold2) return tax2;
        if (dropBps >= taxThreshold1) return tax1;
        return 0;
    }

    function isTradingAllowed() external view returns (bool) {
        return currentPhase != Phase.ONE;
    }
}