// SPDX-License-Identifier: MIT  
pragma solidity ^0.8.19;  
  
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";  
import "@openzeppelin/contracts/access/Ownable.sol";  
import "@openzeppelin/contracts/security/ReentrancyGuard.sol";  
import "@openzeppelin/contracts/security/Pausable.sol";  
  
interface IProgressiveVesting {  
    function checkMilestones(uint256 uniqueUsers, uint256 tokensUsedPercentage) external;  
}  
  
/**  
 * @title ServicesPayment  
 * @dev Handles payments for platform services and tracks usage metrics  
 */  
contract ServicesPayment is Ownable, ReentrancyGuard, Pausable {  
    IERC20 public immutable token;  
    IProgressiveVesting public vestingContract;  
      
    // Constants  
    uint256 public constant TOTAL_TOKEN_SUPPLY = 1000000000 * 10**18; // 1B tokens  
      
    // State variables  
    mapping(address => bool) public uniqueUsers;  
    mapping(address => uint256) public userTotalSpent;  
    mapping(uint256 => ServiceType) public services;  
      
    struct ServiceType {  
        string name;  
        uint256 price;  
        bool active;  
    }  
      
    struct Payment {  
        address user;  
        uint256 serviceId;  
        uint256 amount;  
        uint256 timestamp;  
    }  
      
    uint256 public uniqueUserCount;  
    uint256 public totalTokensUsed;  
    uint256 public nextServiceId;  
    Payment[] public paymentHistory;  
      
    // Events  
    event ServiceAdded(uint256 indexed serviceId, string name, uint256 price);  
    event ServiceUpdated(uint256 indexed serviceId, string name, uint256 price, bool active);  
    event PaymentMade(address indexed user, uint256 indexed serviceId, uint256 amount, uint256 timestamp);  
    event MilestonesChecked(uint256 uniqueUsers, uint256 tokenUsagePercentage);  
    event VestingContractUpdated(address oldContract, address newContract);  
      
    // Custom errors  
    error InvalidService();  
    error InsufficientPayment();  
    error ServiceInactive();  
    error InvalidAddress();  
    error TransferFailed();  
      
    constructor(address _token, address _vestingContract) {  
        if (_token == address(0) || _vestingContract == address(0)) revert InvalidAddress();  
          
        token = IERC20(_token);  
        vestingContract = IProgressiveVesting(_vestingContract);  
        nextServiceId = 1;  
          
        // Add some default services  
        _addService("Premium Access", 100 * 10**18); // 100 tokens  
        _addService("Data Analytics", 50 * 10**18);  // 50 tokens  
        _addService("API Calls", 10 * 10**18);       // 10 tokens  
    }  
      
    /**  
     * @dev Add a new service  
     */  
    function addService(string calldata name, uint256 price) external onlyOwner {  
        _addService(name, price);  
    }  
      
    function _addService(string memory name, uint256 price) private {  
        services[nextServiceId] = ServiceType({  
            name: name,  
            price: price,  
            active: true  
        });  
          
        emit ServiceAdded(nextServiceId, name, price);  
        nextServiceId++;  
    }  
      
    /**  
     * @dev Update service details  
     */  
    function updateService(  
        uint256 serviceId,  
        string calldata name,  
        uint256 price,  
        bool active  
    ) external onlyOwner {  
        if (serviceId == 0 || serviceId >= nextServiceId) revert InvalidService();  
          
        services[serviceId].name = name;  
        services[serviceId].price = price;  
        services[serviceId].active = active;  
          
        emit ServiceUpdated(serviceId, name, price, active);  
    }  
      
    /**  
     * @dev Pay for a service  
     */  
    function payForService(uint256 serviceId) external nonReentrant whenNotPaused {  
        if (serviceId == 0 || serviceId >= nextServiceId) revert InvalidService();  
          
        ServiceType memory service = services[serviceId];  
        if (!service.active) revert ServiceInactive();  
          
        // Transfer tokens from user  
        bool success = token.transferFrom(msg.sender, address(this), service.price);  
        if (!success) revert TransferFailed();  
          
        // Track unique users  
        if (!uniqueUsers[msg.sender]) {  
            uniqueUsers[msg.sender] = true;  
            uniqueUserCount++;  
        }  
          
        // Update spending records  
        userTotalSpent[msg.sender] += service.price;  
        totalTokensUsed += service.price;  
          
        // Record payment  
        paymentHistory.push(Payment({  
            user: msg.sender,  
            serviceId: serviceId,  
            amount: service.price,  
            timestamp: block.timestamp  
        }));  
          
        emit PaymentMade(msg.sender, serviceId, service.price, block.timestamp);  
          
        // Check milestones  
        _checkAndUpdateMilestones();  
    }  
      
    /**  
     * @dev Batch payment for multiple services  
     */  
    function batchPayForServices(uint256[] calldata serviceIds) external nonReentrant whenNotPaused {  
        uint256 totalCost = 0;  
          
        // Calculate total cost and validate services  
        for (uint256 i = 0; i < serviceIds.length; i++) {  
            uint256 serviceId = serviceIds[i];  
            if (serviceId == 0 || serviceId >= nextServiceId) revert InvalidService();  
            if (!services[serviceId].active) revert ServiceInactive();  
            totalCost += services[serviceId].price;  
        }  
          
        // Transfer total tokens from user  
        bool success = token.transferFrom(msg.sender, address(this), totalCost);  
        if (!success) revert TransferFailed();  
          
        // Track unique users  
        if (!uniqueUsers[msg.sender]) {  
            uniqueUsers[msg.sender] = true;  
            uniqueUserCount++;  
        }  
          
        // Update spending and record payments  
        userTotalSpent[msg.sender] += totalCost;  
        totalTokensUsed += totalCost;  
          
        for (uint256 i = 0; i < serviceIds.length; i++) {  
            uint256 serviceId = serviceIds[i];  
            uint256 price = services[serviceId].price;  
              
            paymentHistory.push(Payment({  
                user: msg.sender,  
                serviceId: serviceId,  
                amount: price,  
                timestamp: block.timestamp  
            }));  
              
            emit PaymentMade(msg.sender, serviceId, price, block.timestamp);  
        }  
          
        // Check milestones  
        _checkAndUpdateMilestones();  
    }  
      
    /**  
     * @dev Check and update milestones in vesting contract  
     */  
    function _checkAndUpdateMilestones() private {  
        uint256 tokenUsagePercentage = (totalTokensUsed * 100) / TOTAL_TOKEN_SUPPLY;  
        vestingContract.checkMilestones(uniqueUserCount, tokenUsagePercentage);  
        emit MilestonesChecked(uniqueUserCount, tokenUsagePercentage);  
    }  
      
    /**  
     * @dev Manual milestone check (can be called by anyone)  
     */  
    function checkMilestones() external {  
        _checkAndUpdateMilestones();  
    }  
      
    /**  
     * @dev Update vesting contract address  
     */  
    function updateVestingContract(address _newVestingContract) external onlyOwner {  
        if (_newVestingContract == address(0)) revert InvalidAddress();  
        address oldContract = address(vestingContract);  
        vestingContract = IProgressiveVesting(_newVestingContract);  
        emit VestingContractUpdated(oldContract, _newVestingContract);  
    }  
      
    /**  
     * @dev Withdraw accumulated tokens (only owner)  
     */  
    function withdrawTokens(uint256 amount) external onlyOwner {  
        bool success = token.transfer(msg.sender, amount);  
        if (!success) revert TransferFailed();  
    }  
      
    /**  
     * @dev Emergency token withdrawal  
     */  
    function emergencyWithdraw() external onlyOwner {  
        uint256 balance = token.balanceOf(address(this));  
        if (balance > 0) {  
            bool success = token.transfer(msg.sender, balance);  
            if (!success) revert TransferFailed();  
        }  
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
    function getServiceInfo(uint256 serviceId) external view returns (  
        string memory name,  
        uint256 price,  
        bool active  
    ) {  
        ServiceType memory service = services[serviceId];  
        return (service.name, service.price, service.active);  
    }  
      
    function getUserStats(address user) external view returns (  
        bool isUniqueUser,  
        uint256 totalSpent  
    ) {  
        return (uniqueUsers[user], userTotalSpent[user]);  
    }  
      
    function getPlatformStats() external view returns (  
        uint256 _uniqueUserCount,  
        uint256 _totalTokensUsed,  
        uint256 tokenUsagePercentage,  
        uint256 totalPayments  
    ) {  
        return (  
            uniqueUserCount,  
            totalTokensUsed,  
            (totalTokensUsed * 100) / TOTAL_TOKEN_SUPPLY,  
            paymentHistory.length  
        );  
    }  
      
    function getPaymentHistory(uint256 offset, uint256 limit)   
        external   
        view   
        returns (Payment[] memory)   
    {  
        require(offset < paymentHistory.length, "Offset out of bounds");  
          
        uint256 end = offset + limit;  
        if (end > paymentHistory.length) {  
            end = paymentHistory.length;  
        }  
          
        Payment[] memory result = new Payment[](end - offset);  
        for (uint256 i = offset; i < end; i++) {  
            result[i - offset] = paymentHistory[i];  
        }  
          
        return result;  
    }  
}