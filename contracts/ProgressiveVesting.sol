// SPDX-License-Identifier: MIT  
pragma solidity ^0.8.19;  
  
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";  
import "@openzeppelin/contracts/access/Ownable.sol";  
import "@openzeppelin/contracts/security/ReentrancyGuard.sol";  
import "@openzeppelin/contracts/security/Pausable.sol";  
import "@openzeppelin/contracts/utils/math/SafeMath.sol";  
  
/**  
 * @title ProgressiveVesting  
 * @dev Manages progressive token vesting based on platform usage milestones  
 */  
contract ProgressiveVesting is Ownable, ReentrancyGuard, Pausable {  
    using SafeMath for uint256;  
  
    IERC20 public immutable token;  
    address public servicesContract;  
    address public lpPool;  
      
    // Milestone tracking  
    enum MilestoneState { NotReached, Reached, TokensReleased }  
      
    struct Milestone {  
        uint256 uniqueUsersTarget;  
        uint256 tokenUsagePercentage;  
        uint256 releasePercentage;  
        MilestoneState state;  
        uint256 tokensToRelease;  
        uint256 tokensSold;  
        uint256 priceDiscount; // in basis points (1000 = 10%)  
    }  
      
    struct InvestorAllocation {  
        uint256 totalAllocation;  
        uint256 purchased;  
        uint256 lastClaimTime;  
        uint256 totalClaimed;  
    }  
      
    // Constants  
    uint256 public constant TOTAL_VESTING_SUPPLY = 300000000 * 10**18; // 30% of 1B tokens  
    uint256 public constant VESTING_DURATION = 24 * 30 days; // 24 months  
    uint256 public constant VESTING_INTERVAL = 30 days; // Monthly  
    uint256 public constant BASIS_POINTS = 10000;  
      
    // State variables  
    mapping(uint256 => Milestone) public milestones;  
    mapping(address => mapping(uint256 => InvestorAllocation)) public investorAllocations;  
    mapping(address => bool) public whitelistedInvestors;  
      
    uint256 public deploymentTime;  
    uint256 public totalTokensInContract;  
    uint256 public currentMilestone;  
      
    // Events  
    event MilestoneReached(uint256 indexed milestoneId, uint256 tokensReleased);  
    event InvestorWhitelisted(address indexed investor, uint256 indexed milestoneId, uint256 allocation);  
    event TokensPurchased(address indexed investor, uint256 indexed milestoneId, uint256 amount, uint256 price);  
    event TokensClaimed(address indexed investor, uint256 amount);  
    event ServicesContractUpdated(address oldContract, address newContract);  
    event LPPoolUpdated(address oldPool, address newPool);  
      
    // Custom errors  
    error InvalidMilestone();  
    error MilestoneNotReached();  
    error InsufficientAllocation();  
    error InsufficientTokensAvailable();  
    error InvalidPriceData();  
    error NoTokensToClaim();  
    error InvalidAddress();  
    error UnauthorizedCaller();  
      
    constructor(  
        address _token,  
        address _servicesContract,  
        address _lpPool  
    ) {  
        if (_token == address(0) || _servicesContract == address(0) || _lpPool == address(0)) {  
            revert InvalidAddress();  
        }  
          
        token = IERC20(_token);  
        servicesContract = _servicesContract;  
        lpPool = _lpPool;  
        deploymentTime = block.timestamp;  
          
        // Initialize milestones  
        _initializeMilestones();  
    }  
      
    function _initializeMilestones() private {  
        milestones[1] = Milestone({  
            uniqueUsersTarget: 1000,  
            tokenUsagePercentage: 0,  
            releasePercentage: 10, // 10% of vesting supply  
            state: MilestoneState.NotReached,  
            tokensToRelease: TOTAL_VESTING_SUPPLY.mul(10).div(100),  
            tokensSold: 0,  
            priceDiscount: 1000 // 10% discount  
        });  
          
        milestones[2] = Milestone({  
            uniqueUsersTarget: 0,  
            tokenUsagePercentage: 5, // 5% of total supply used  
            releasePercentage: 10,  
            state: MilestoneState.NotReached,  
            tokensToRelease: TOTAL_VESTING_SUPPLY.mul(10).div(100),  
            tokensSold: 0,  
            priceDiscount: 1000  
        });  
          
        milestones[3] = Milestone({  
            uniqueUsersTarget: 0,  
            tokenUsagePercentage: 30, // 30% of total supply used  
            releasePercentage: 10,  
            state: MilestoneState.NotReached,  
            tokensToRelease: TOTAL_VESTING_SUPPLY.mul(10).div(100),  
            tokensSold: 0,  
            priceDiscount: 1000  
        });  
    }  
      
    /**  
     * @dev Called by services contract to check and update milestones  
     */  
    function checkMilestones(uint256 uniqueUsers, uint256 tokensUsedPercentage) external {  
        if (msg.sender != servicesContract) {  
            revert UnauthorizedCaller();  
        }  
          
        // Check milestone 1: 1000 unique users  
        if (milestones[1].state == MilestoneState.NotReached && uniqueUsers >= 1000) {  
            _activateMilestone(1);  
        }  
          
        // Check milestone 2: 5% token usage  
        if (milestones[2].state == MilestoneState.NotReached && tokensUsedPercentage >= 5) {  
            _activateMilestone(2);  
        }  
          
        // Check milestone 3: 30% token usage  
        if (milestones[3].state == MilestoneState.NotReached && tokensUsedPercentage >= 30) {  
            _activateMilestone(3);  
        }  
    }  
      
    function _activateMilestone(uint256 milestoneId) private {  
        milestones[milestoneId].state = MilestoneState.Reached;  
        emit MilestoneReached(milestoneId, milestones[milestoneId].tokensToRelease);  
    }  
      
    /**  
     * @dev Add investor allocation for a specific milestone  
     */  
    function addInvestorAllocation(  
        address investor,  
        uint256 milestoneId,  
        uint256 allocation  
    ) external onlyOwner {  
        if (investor == address(0)) revert InvalidAddress();  
        if (milestoneId == 0 || milestoneId > 3) revert InvalidMilestone();  
          
        investorAllocations[investor][milestoneId].totalAllocation = allocation;  
        whitelistedInvestors[investor] = true;  
          
        emit InvestorWhitelisted(investor, milestoneId, allocation);  
    }  
      
    /**  
     * @dev Purchase tokens from available milestone allocation  
     */  
    function purchaseTokens(uint256 milestoneId, uint256 amount) external nonReentrant whenNotPaused {  
        if (milestoneId == 0 || milestoneId > 3) revert InvalidMilestone();  
        if (milestones[milestoneId].state != MilestoneState.Reached) revert MilestoneNotReached();  
          
        InvestorAllocation storage allocation = investorAllocations[msg.sender][milestoneId];  
          
        if (allocation.totalAllocation == 0) revert InsufficientAllocation();  
        if (allocation.purchased.add(amount) > allocation.totalAllocation) revert InsufficientAllocation();  
        if (milestones[milestoneId].tokensSold.add(amount) > milestones[milestoneId].tokensToRelease) {  
            revert InsufficientTokensAvailable();  
        }  
          
        uint256 price = _getDiscountedPrice(milestoneId, amount);  
          
        // Transfer payment (assuming ETH payment for simplicity)  
        require(msg.value >= price, "Insufficient payment");  
          
        allocation.purchased = allocation.purchased.add(amount);  
        allocation.lastClaimTime = block.timestamp;  
        milestones[milestoneId].tokensSold = milestones[milestoneId].tokensSold.add(amount);  
          
        // Refund excess payment  
        if (msg.value > price) {  
            payable(msg.sender).transfer(msg.value.sub(price));  
        }  
          
        emit TokensPurchased(msg.sender, milestoneId, amount, price);  
    }  
      
    /**  
     * @dev Calculate discounted price based on LP pool price  
     */  
    function _getDiscountedPrice(uint256 milestoneId, uint256 amount) private view returns (uint256) {  
        // This is a simplified price calculation  
        // In practice, you'd integrate with your LP pool to get current price  
        uint256 lpPrice = _getLPPoolPrice();  
        uint256 discount = milestones[milestoneId].priceDiscount;  
        uint256 discountedPrice = lpPrice.mul(BASIS_POINTS.sub(discount)).div(BASIS_POINTS);  
        return amount.mul(discountedPrice).div(10**18);  
    }  
      
    /**  
     * @dev Get current price from LP pool (placeholder implementation)  
     */  
    function _getLPPoolPrice() private view returns (uint256) {  
        // Placeholder - integrate with your actual LP pool  
        // This would typically call a function on your LP pool contract  
        return 0.001 ether; // Example: 0.001 ETH per token  
    }  
      
    /**  
     * @dev Claim vested tokens  
     */  
    function claimTokens() external nonReentrant {  
        uint256 claimableAmount = getClaimableTokens(msg.sender);  
        if (claimableAmount == 0) revert NoTokensToClaim();  
          
        // Update claimed amounts for all milestones  
        for (uint256 i = 1; i <= 3; i++) {  
            InvestorAllocation storage allocation = investorAllocations[msg.sender][i];  
            if (allocation.purchased > 0) {  
                uint256 vestedAmount = _calculateVestedAmount(allocation.purchased, allocation.lastClaimTime);  
                uint256 newlyClaimed = vestedAmount.sub(allocation.totalClaimed);  
                allocation.totalClaimed = allocation.totalClaimed.add(newlyClaimed);  
            }  
        }  
          
        require(token.transfer(msg.sender, claimableAmount), "Token transfer failed");  
        emit TokensClaimed(msg.sender, claimableAmount);  
    }  
      
    /**  
     * @dev Calculate claimable tokens for an investor  
     */  
    function getClaimableTokens(address investor) public view returns (uint256) {  
        uint256 totalClaimable = 0;  
          
        for (uint256 i = 1; i <= 3; i++) {  
            InvestorAllocation memory allocation = investorAllocations[investor][i];  
            if (allocation.purchased > 0) {  
                uint256 vestedAmount = _calculateVestedAmount(allocation.purchased, allocation.lastClaimTime);  
                totalClaimable = totalClaimable.add(vestedAmount.sub(allocation.totalClaimed));  
            }  
        }  
          
        return totalClaimable;  
    }  
      
    /**  
     * @dev Calculate vested amount based on time elapsed  
     */  
    function _calculateVestedAmount(uint256 totalPurchased, uint256 purchaseTime) private view returns (uint256) {  
        if (block.timestamp < purchaseTime) return 0;  
          
        uint256 timeElapsed = block.timestamp.sub(purchaseTime);  
        uint256 vestingPeriods = timeElapsed.div(VESTING_INTERVAL);  
          
        if (vestingPeriods >= 24) {  
            return totalPurchased; // Fully vested after 24 months  
        }  
          
        return totalPurchased.mul(vestingPeriods).div(24);  
    }  
      
    /**  
     * @dev Update services contract address  
     */  
    function updateServicesContract(address _newServicesContract) external onlyOwner {  
        if (_newServicesContract == address(0)) revert InvalidAddress();  
        address oldContract = servicesContract;  
        servicesContract = _newServicesContract;  
        emit ServicesContractUpdated(oldContract, _newServicesContract);  
    }  
      
    /**  
     * @dev Update LP pool address  
     */  
    function updateLPPool(address _newLPPool) external onlyOwner {  
        if (_newLPPool == address(0)) revert InvalidAddress();  
        address oldPool = lpPool;  
        lpPool = _newLPPool;  
        emit LPPoolUpdated(oldPool, _newLPPool);  
    }  
      
    /**  
     * @dev Deposit tokens to contract (called during initial setup)  
     */  
    function depositTokens(uint256 amount) external onlyOwner {  
        require(token.transferFrom(msg.sender, address(this), amount), "Token transfer failed");  
        totalTokensInContract = totalTokensInContract.add(amount);  
    }  
      
    /**  
     * @dev Emergency withdrawal (only owner)  
     */  
    function emergencyWithdraw(uint256 amount) external onlyOwner {  
        require(token.transfer(msg.sender, amount), "Token transfer failed");  
    }  
      
    /**  
     * @dev Withdraw ETH from contract  
     */  
    function withdrawETH() external onlyOwner {  
        uint256 balance = address(this).balance;  
        require(balance > 0, "No ETH to withdraw");  
        payable(owner()).transfer(balance);  
    }  
      
    /**  
     * @dev Pause contract  
     */  
    function pause() external onlyOwner {  
        _pause();  
    }  
      
    /**  
     * @dev Unpause contract  
     */  
    function unpause() external onlyOwner {  
        _unpause();  
    }  
      
    // View functions  
    function getMilestoneInfo(uint256 milestoneId) external view returns (  
        uint256 uniqueUsersTarget,  
        uint256 tokenUsagePercentage,  
        uint256 releasePercentage,  
        MilestoneState state,  
        uint256 tokensToRelease,  
        uint256 tokensSold  
    ) {  
        Milestone memory milestone = milestones[milestoneId];  
        return (  
            milestone.uniqueUsersTarget,  
            milestone.tokenUsagePercentage,  
            milestone.releasePercentage,  
            milestone.state,  
            milestone.tokensToRelease,  
            milestone.tokensSold  
        );  
    }  
      
    function getInvestorAllocation(address investor, uint256 milestoneId) external view returns (  
        uint256 totalAllocation,  
        uint256 purchased,  
        uint256 lastClaimTime,  
        uint256 totalClaimed  
    ) {  
        InvestorAllocation memory allocation = investorAllocations[investor][milestoneId];  
        return (allocation.totalAllocation, allocation.purchased, allocation.lastClaimTime, allocation.totalClaimed);  
    }  
      
    receive() external payable {}  
}