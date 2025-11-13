// SPDX-License-Identifier: GPL-3.0
pragma solidity ^0.8.26;

/**
 * @title UchashtiBank
 * @notice A banking-style smart contract supporting deposits, withdrawals,
 * shared “pockets”, user roles, pocket role permissions, and interest payouts.
 * @dev Uses per-minute interest rates (BPS per minute). Supports multi-user pockets.
 */
contract UchashtiBank {

    // ------------------------------------------------------------------------
    // ENUMS
    // ------------------------------------------------------------------------

    /**
     * @notice Defines the different levels of bank users.
     */
    enum UserRole{NONE, CUSTOMER, ADMIN, OWNER}

    /**
     * @notice Defines access levels for users within a pocket.
     */
    enum PocketUserRoles {NONE, USER, ADMIN}

    /**
     * @notice Types of pocket transactions.
     */
    enum PocketTransactionType {DEPOSIT, WITHDRAWAL}

    // ------------------------------------------------------------------------
    // STATE VARIABLES
    // ------------------------------------------------------------------------

    /// @notice Indicates whether the bank is active.
    bool public active;

    /// @notice Interest rate for new deposits in basis points per minute.
    uint newDepositsInterestBPSPerMinute;

    // ------------------------------------------------------------------------
    // STRUCTS
    // ------------------------------------------------------------------------

    /**
     * @notice Stores a user’s main deposit details.
     * @dev A user may hold only one deposit at a time.
     */
    struct DepositHistory {
        uint256 amount;
        uint256 depositTimestamp;
        uint256 depositMaturity;
        uint256 withdrawalTimestamp;
        uint256 interestRateBPSPerMinute;
    }

    /**
     * @notice Represents a shared user-controlled pocket.
     * @dev Each pocket has its own deposit history and authorized users.
     */
    struct Pocket {
        uint256 amount;
        PocketTransactionHistory[] transactions;
        uint16 earliestActiveDeposit;
        mapping(address => PocketAuthorizedUser) authorizedUsers;
        uint16 transactionsCount;
        uint256 interestRateInBPS;
        uint256 creationTimestamp;
        address owner;
    }

    /**
     * @notice Historical record of a pocket transaction.
     */
    struct PocketTransactionHistory {
        PocketTransactionType transactionType;
        uint256 amount;
        uint256 amountLeft;
        uint256 withdrawInterest;
        uint256 timestamp;
        address user;
    }

    
    /**
     * @notice Describes a pocket user’s role + withdrawal permissions.
     */
    struct PocketAuthorizedUser {
        PocketUserRoles role;
        bool canWithdraw;
    }

    /**
     * @notice Bank user metadata: role + activation status.
     */
    struct User {
        UserRole role;
        bool isActive;
    }

    // ------------------------------------------------------------------------
    // MAPPINGS
    // ------------------------------------------------------------------------

    /// @notice Mapping of single-deposit-per-user.
    mapping (address => DepositHistory) private deposits;

    /// @notice Mapping of user → pockets they own.
    mapping (address => Pocket[]) private pockets;
    
    /// @notice Mapping of wallet → user metadata.
    mapping (address => User) private users;

    // ------------------------------------------------------------------------
    // MODIFIERS
    // ------------------------------------------------------------------------

    /**
     * @notice Ensures the caller is the bank owner.
     */
    modifier onlyOwner() {
        if (!checkUserHasRole(UserRole.OWNER)) {
            revert('Only owner can execute this.');
        }
        _;
    }
    
    /**
     * @notice Ensures the caller is either an admin or owner.
     */
    modifier onlyAdminOrOwner() {
        if (!checkUserHasRole(UserRole.OWNER) && !checkUserHasRole(UserRole.ADMIN)) {
            revert('Only administrators or the owner can execute this.');
        }
        _;
    }
    
    /**
     * @notice Ensures the caller is at least a customer.
     */
    modifier onlyCustomers() {
        if (checkUserHasRole(UserRole.NONE)) {
            revert('Only customers can execute this.');
        }
        _;
    }

    /**
     * @notice Ensures the user is activated.
     */
    modifier onlyActiveUser() {
        if (users[msg.sender].isActive == false) {
            revert('Only active users can execute this.');
        }
        _;
    }

    /**
     * @notice Ensures the caller has an existing deposit.
     */
    modifier onlyDepositors() {
        if (deposits[msg.sender].depositTimestamp == 0)
        {
            revert('Only depositors can execute withdrawal.');
        }
        _;
    }

    /**
     * @notice Ensures deposit has reached maturity.
     */
    modifier onlyMatureDeposits() {
        if (deposits[msg.sender].depositMaturity > block.timestamp) 
        {
            revert('You deposit has not reached maturity yet.');
        }
        _;
    }

    /**
     * @notice Ensures a withdrawal amount is valid.
     */
    modifier onlyWithSufficientDeposit(uint256 amount){
        if(amount == 0)
        {
            revert('Cannot withdraw zero amount.');
        }

        if(deposits[msg.sender].amount < amount)
        {
            revert('Insufficient deposit amount.');
        }
        _;
    }

    /**
     * @notice Ensures the bank is currently active.
     */
    modifier onlyIfBankActive() {
        if (!active)
            revert('Bank is inactive.');
        _;
    }

    /**
     * @notice Ensures deposit amount sent is greater than zero.
     */
    modifier onlyValidDepositAmount() {
        require(msg.value > 0, 'Please send some ETH.');
        _;
    }

    // ------------------- Pocket Modifiers -------------------

    /**
     * @notice Ensures the pocket exists.
     * @param _pocketOwner The owner of the pocket.
     * @param _pocketIndex Index of the pocket.
     */
    modifier pocketExists(address _pocketOwner, uint _pocketIndex) {
        require(pockets[_pocketOwner].length != 0, "This user has no pockets");
        require(_pocketIndex < pockets[_pocketOwner].length, "A pocket with that index does not exist");
        _;
    }

    /**
     * @notice Restricts access to pocket users or owner.
     */
    modifier pocketOnlyUsers(address _pocketOwner, uint _pocketIndex)
    {
        if(msg.sender != _pocketOwner && 
            (pockets[_pocketOwner][_pocketIndex].authorizedUsers[msg.sender].role == PocketUserRoles.NONE)
        )
        {
            revert("Only pocket users can execute this function");
        }
        _;
    }

    /**
     * @notice Ensures the caller has withdrawal permissions.
     */
    modifier pocketCanWithdraw(address _pocketOwner, uint _pocketIndex) 
    {
        if(msg.sender != _pocketOwner && !pockets[_pocketOwner][_pocketIndex].authorizedUsers[msg.sender].canWithdraw)
        {
            revert("You do not have permission to withdraw from this pocket");
        }
        _;
    }

    /**
     * @notice Ensures a pocket transaction exists.
     */
    modifier onlyIfPocketTransactionExists(address _pocketOwner, uint _pocketIndex, uint _transactionIndex ) {
        require(pockets[_pocketOwner][_pocketIndex].transactionsCount != 0, "This pocket has no transactions");
        require(_transactionIndex < pockets[_pocketOwner][_pocketIndex].transactionsCount, "A transaction with that index does not exist in this pocket");
        _;
    }

    /**
     * @notice Ensures the caller is pocket owner or pocket admin.
     */
    modifier pocketOnlyOwnerOrAdmin(address _pocketOwner, uint _pocketIndex) {
        if(msg.sender != _pocketOwner && 
            (pockets[_pocketOwner][_pocketIndex].authorizedUsers[msg.sender].role != PocketUserRoles.ADMIN)
        )
        {
            revert("Only pocket owner or admins can execute this function");
        }
        _;
    }

    // ------------------------------------------------------------------------
    // CONSTRUCTOR
    // ------------------------------------------------------------------------

    /**
     * @notice Initializes the contract and assigns the deployer as Owner.
     * @dev Sets default interest rate.
     */
    constructor() {
        User memory ownerUser = User({
            role: UserRole.OWNER,
            isActive: true
        });
        users[msg.sender] = ownerUser;
        newDepositsInterestBPSPerMinute = 100;
    }

    /// @notice Rejects direct ETH transfers.
    receive() external payable {
        revert("Direct deposits are not supported");
    }

    // ------------------------------------------------------------------------
    // USER FUNCTIONS
    // ------------------------------------------------------------------------

    /**
     * @notice Returns the total ETH held in the contract.
     * @return The ETH balance.
     */
    function getEthBalance() external view returns (uint256) { 
        return address(this).balance;
    }

    /**
     * @notice Customer deposits ETH into their personal deposit.
     * @dev Only one active deposit allowed per user.
     * @dev Interest matures in 2 minutes.
     */
    function depositEtherClient() onlyIfBankActive onlyCustomers onlyActiveUser onlyValidDepositAmount external payable {
        require(deposits[msg.sender].depositTimestamp == 0, 'You have already deposited.');
        
        DepositHistory memory newDeposit = DepositHistory({
            amount: msg.value,
            depositTimestamp: block.timestamp,
            depositMaturity: block.timestamp + 2 minutes,
            withdrawalTimestamp: 0,
            interestRateBPSPerMinute: newDepositsInterestBPSPerMinute
        });
        deposits[msg.sender] = newDeposit;

        emit BankUserMakeDeposit(msg.sender, msg.value);
    }

    /**
     * @notice Withdraws matured deposit + interest.
     * @dev Interest is computed per minute using BPS.
     */
    function withdraw() onlyIfBankActive onlyCustomers onlyActiveUser onlyDepositors onlyMatureDeposits external {      
        DepositHistory storage deposit = deposits[msg.sender]; 
        deposit.withdrawalTimestamp = block.timestamp;
        uint256 interestTime = block.timestamp - deposit.depositTimestamp;
        uint withdrawInterestPercentage = (interestTime / 60) * deposit.interestRateBPSPerMinute;
        uint256 withdrawWithInterest = deposit.amount + (deposit.amount * withdrawInterestPercentage) / 100;

        require(address(this).balance >= withdrawWithInterest, "Bank cannot payout interest, contact owner");

        payable(msg.sender).transfer(withdrawWithInterest);
        emit BankUserWithdrawDeposit(msg.sender, withdrawWithInterest);
    }

    // ------------------------------------------------------------------------
    // POCKET FUNCTIONS
    // ------------------------------------------------------------------------

    /**
     * @notice Creates a new empty pocket for the caller.
     */
    function createPocket() external onlyIfBankActive onlyCustomers onlyActiveUser {
        pockets[msg.sender].push();
        Pocket storage newPocket = pockets[msg.sender][pockets[msg.sender].length - 1];

        newPocket.owner = msg.sender;
        newPocket.amount = 0;
        newPocket.transactionsCount = 0;
        newPocket.interestRateInBPS = newDepositsInterestBPSPerMinute;
        newPocket.creationTimestamp = block.timestamp;
    }

    /**
     * @notice Deposits ETH into a pocket.
     * @param _pocketOwner Owner of the pocket.
     * @param _pocketIndex Index of the pocket.
     */
    function depositPocket(address _pocketOwner, uint _pocketIndex) external payable onlyIfBankActive onlyCustomers onlyActiveUser onlyValidDepositAmount pocketExists(_pocketOwner, _pocketIndex) pocketOnlyUsers(_pocketOwner, _pocketIndex)  {
        PocketTransactionHistory memory transaction = PocketTransactionHistory({
            transactionType: PocketTransactionType.DEPOSIT,
            amount: msg.value,
            amountLeft: msg.value,
            timestamp: block.timestamp,
            withdrawInterest: 0,
            user: msg.sender
        });
        
        pockets[_pocketOwner][_pocketIndex].amount += msg.value;
        pockets[_pocketOwner][_pocketIndex].transactions.push(transaction);
        pockets[_pocketOwner][_pocketIndex].transactionsCount++;
    }

    /**
     * @notice Withdraws ETH + interest from a pocket.
     * @param _pocketOwner Owner of the pocket.
     * @param _pocketIndex Index of the pocket.
     * @param _withdrawAmount Amount to withdraw.
     */
    function withdrawPocket(address _pocketOwner, uint _pocketIndex, uint256 _withdrawAmount) external onlyIfBankActive onlyCustomers onlyActiveUser pocketExists(_pocketOwner, _pocketIndex) pocketOnlyUsers(_pocketOwner, _pocketIndex) pocketCanWithdraw(_pocketOwner, _pocketIndex) {
        require(_withdrawAmount > 0, "Withdraw amount must be greated than 0");
        require(pockets[_pocketOwner][_pocketIndex].amount >= _withdrawAmount, "Insufficient pocket balance");

        uint256 withdrawInterest = calculatePocketWithdrawalInterest(_pocketOwner, _pocketIndex, pockets[_pocketOwner][_pocketIndex], _withdrawAmount);
        
        require(address(this).balance >= _withdrawAmount + withdrawInterest, "Bank cannot payout interest, contact owner");

        PocketTransactionHistory memory transaction = PocketTransactionHistory({
            transactionType: PocketTransactionType.WITHDRAWAL,
            amount: _withdrawAmount,
            amountLeft: _withdrawAmount,
            timestamp: block.timestamp,
            withdrawInterest: withdrawInterest,
            user: msg.sender
        });
        
        pockets[_pocketOwner][_pocketIndex].amount -= _withdrawAmount;
        pockets[_pocketOwner][_pocketIndex].transactions.push(transaction);
        pockets[_pocketOwner][_pocketIndex].transactionsCount++;

        payable(msg.sender).transfer(_withdrawAmount + withdrawInterest);
    }

    /**
     * @notice Updates a user's role and permissions inside a pocket.
     * @param _pocketOwner Pocket owner.
     * @param _pocketIndex Pocket index.
     * @param _updatedUser Address of user being updated.
     * @param _updatedUserRole Role assigned.
     * @param _updatedUserCanWithdraw Permission to withdraw.
     */
    function updatePocketUser(address _pocketOwner, uint _pocketIndex, address _updatedUser, PocketUserRoles _updatedUserRole, bool _updatedUserCanWithdraw) external onlyIfBankActive onlyCustomers onlyActiveUser pocketExists(_pocketOwner, _pocketIndex) pocketOnlyOwnerOrAdmin(_pocketOwner, _pocketIndex) {
        require(msg.sender != _updatedUser, "Cannot update yourself");
        require(_pocketOwner != _updatedUser, "Cannot update pocket owner user");

        if(_updatedUserRole == PocketUserRoles.ADMIN && msg.sender != _pocketOwner)
        {
            revert("Only pocket owner can add new admins");
        }

        PocketAuthorizedUser memory updatedUser = pockets[_pocketOwner][_pocketIndex].authorizedUsers[_updatedUser];
        
        updatedUser.role = _updatedUserRole;
        updatedUser.canWithdraw = _updatedUserCanWithdraw;

        pockets[_pocketOwner][_pocketIndex].authorizedUsers[_updatedUser] = updatedUser;
    }

    // ------------------------------------------------------------------------
    // VIEW FUNCTIONS (POCKET)
    // ------------------------------------------------------------------------

    /**
     * @notice Returns how many pockets a user owns.
     * @return pocketsCount Number of pockets.
     */
    function getPockets(address _pocketOwner) external view returns (uint256 pocketsCount) {
        return pockets[_pocketOwner].length;
    }

    /**
     * @notice Fetches pocket balance.
     */
    function getPocketBalance(address _pocketOwner, uint _pocketIndex) external view pocketExists(_pocketOwner, _pocketIndex) pocketOnlyUsers(_pocketOwner, _pocketIndex) returns (uint256 balance) {
        return pockets[_pocketOwner][_pocketIndex].amount;
    }

    /**
     * @notice Returns number of transactions in pocket.
     */
    function getPocketTransactions(address _pocketOwner, uint _pocketIndex) external view pocketExists(_pocketOwner, _pocketIndex) pocketOnlyUsers(_pocketOwner, _pocketIndex) returns (uint256 transactionsCount) {
        return pockets[_pocketOwner][_pocketIndex].transactionsCount;
    }

    /**
     * @notice Returns a pocket transaction by index.
     */
    function getPocketTransactionById(address _pocketOwner, uint _pocketIndex, uint _transactionIndex) external view pocketExists(_pocketOwner, _pocketIndex) pocketOnlyUsers(_pocketOwner, _pocketIndex) onlyIfPocketTransactionExists(_pocketOwner, _pocketIndex, _transactionIndex) returns (PocketTransactionHistory memory transaction) {
        return pockets[_pocketOwner][_pocketIndex].transactions[_transactionIndex];
    }

    // ------------------------------------------------------------------------
    // ADMIN FUNCTIONS
    // ------------------------------------------------------------------------

    /**
     * @notice Allows the contract owner to deposit ETH (bank reserves).
     */
    function depositEtherOwner() external payable onlyOwner onlyValidDepositAmount {
        
    }

    /**
     * @notice Updates bank user role + active status.
     */
    function updateBankUser(address _updateUser, UserRole _newUserRole, bool _newIsActive) external onlyAdminOrOwner {
        require(_updateUser != msg.sender, "Cannot update yourself");
        
        if((_newUserRole != UserRole.CUSTOMER && _newUserRole != UserRole.NONE) 
        && !checkUserHasRole(UserRole.OWNER)) {
            revert("Administrators cannot update roles higher than CUSTOMER");
        }

        User memory newUserData = users[_updateUser];


        if(newUserData.role == UserRole.OWNER && !checkUserHasRole(UserRole.OWNER))
        {
            revert("Only an owner can update an owner");
        }

        newUserData.role = _newUserRole;
        newUserData.isActive = _newIsActive;
        users[_updateUser] = newUserData;

        emit BankUserUpdated(_updateUser, newUserData);
    }

    /**
     * @notice Returns a user’s info.
     */
    function getBankUser(address _user) external view onlyAdminOrOwner returns (User memory user) {
        return users[_user];
    }

    /**
     * @notice Updates global deposit interest rate.
     */
    function changeNewDepositInterestPercentage(uint256 _newInterestBPS) external onlyAdminOrOwner {
        newDepositsInterestBPSPerMinute = _newInterestBPS;
        emit BankInterestPercentageUpdated(_newInterestBPS);
    }

    /**
     * @notice Activates or deactivates the entire bank.
     */
    function setBankStatus(bool _bankStatus) external onlyOwner {
        active = _bankStatus;

        emit BankStatusChanged(_bankStatus);
    }

    // ------------------------------------------------------------------------
    // INTERNAL FUNCTIONS
    // ------------------------------------------------------------------------

    /**
     * @notice Checks caller’s role.
     */
    function checkUserHasRole(UserRole _role) internal view returns (bool result)
    {
        return users[msg.sender].role == _role;
    }

    /**
     * @notice Calculates interest owed when withdrawing from a pocket.
     * @dev Withdraws from earliest deposits first ("FIFO").
     * @return interest Amount of interest earned.
     */
    function calculatePocketWithdrawalInterest(address _pocketOwner, uint _pocketIndex, Pocket storage _pocket, uint256 _withdrawAmount) internal returns (uint256 interest) {
        uint256 interestAmount = 0;
        uint256 withdrawAmount = _withdrawAmount;

        PocketTransactionHistory[] memory transactions = _pocket.transactions;
        uint16 earliestAvailableTransaction = _pocket.earliestActiveDeposit; 

        while(withdrawAmount > 0)
        {
            if(withdrawAmount > transactions[earliestAvailableTransaction].amountLeft)
            {
                uint256 interestTime = block.timestamp - transactions[earliestAvailableTransaction].timestamp;
                uint withdrawInterestPercentage = (interestTime / 60) * _pocket.interestRateInBPS;

                interestAmount += transactions[earliestAvailableTransaction].amountLeft * withdrawInterestPercentage / 10000;

                withdrawAmount -= transactions[earliestAvailableTransaction].amountLeft;
                pockets[_pocketOwner][_pocketIndex].transactions[earliestAvailableTransaction].amountLeft = 0;

                earliestAvailableTransaction++;
            }
            else
            {
                uint256 interestTime = block.timestamp - transactions[earliestAvailableTransaction].timestamp;
                uint withdrawInterestPercentage = (interestTime / 60) * _pocket.interestRateInBPS;

                interestAmount += withdrawAmount * withdrawInterestPercentage / 10000;

                pockets[_pocketOwner][_pocketIndex].transactions[earliestAvailableTransaction].amountLeft -= withdrawAmount;
                withdrawAmount = 0;
            }
        }
        
        pockets[_pocketOwner][_pocketIndex].earliestActiveDeposit = earliestAvailableTransaction;

        return interestAmount;
    }

    // ------------------------------------------------------------------------
    // EVENTS
    // ------------------------------------------------------------------------

    /** @notice Emitted when bank active status is changed. */
    event BankStatusChanged(bool newStatus);

    /** @notice Emitted when a customer makes a deposit. */
    event BankUserMakeDeposit(address indexed user, uint256 depositAmount);

    /** @notice Emitted when a customer withdraws their deposit. */
    event BankUserWithdrawDeposit(address indexed user, uint256 withdrawnAmount);

    /** @notice Emitted when bank user metadata changes. */
    event BankUserUpdated(address indexed user, User userData);

    /** @notice Emitted when interest rate changes. */
    event BankInterestPercentageUpdated(uint256 interestRateBPSPerMinute);
}