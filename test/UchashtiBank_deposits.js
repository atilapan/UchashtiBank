const { expect } = require("chai");
const { ethers } = require("hardhat");
const { time } = require("@nomicfoundation/hardhat-network-helpers");

describe("🏦 UchashtiBank - Deposits Test Suite", function () {
  let bank;
  let owner;
  let admin;
  let user1;
  let user2;
  let stranger;

  const UserRole = {
    NONE: 0,
    CUSTOMER: 1,
    ADMIN: 2,
    OWNER: 3,
  };

  const PocketTransactionType = {
    DEPOSIT: 0,
    WITHDRAWAL: 1,
  };

  // Helper function to convert ETH to Wei
  const toWei = (eth) => ethers.parseEther(eth.toString());

  // Helper function to convert Wei to ETH
  const fromWei = (wei) => ethers.formatEther(wei);

  // Deploy fresh contract before each test
  beforeEach(async function () {
    [owner, admin, user1, user2, stranger] = await ethers.getSigners();

    const UchashtiBank = await ethers.getContractFactory("UchashtiBank");
    bank = await UchashtiBank.connect(owner).deploy();
    await bank.waitForDeployment();
  });

  // ---------------------------------------------------------------------------
  describe("🏗️ Deployment & Initial State", function () {
    it("Should assign OWNER role and active to deployer", async function () {
      const userData = await bank.connect(owner).getBankUser(owner.address);
      expect(userData.role).to.equal(UserRole.OWNER);
      expect(userData.isActive).to.equal(true);
    });

    it("Should start with bank inactive", async function () {
      expect(await bank.active()).to.equal(false);
    });
  });

  // ---------------------------------------------------------------------------
  describe("⚙️ Bank Status & User Management", function () {
    it("Owner can set bank status", async function () {
      await expect(bank.connect(owner).setBankStatus(true))
        .to.emit(bank, "BankStatusChanged")
        .withArgs(true);

      expect(await bank.active()).to.equal(true);
    });

    it("Non-owner cannot set bank status", async function () {
      await expect(
        bank.connect(user1).setBankStatus(true)
      ).to.be.revertedWith("Only owner can execute this.");
    });

    it("Owner can update a user to CUSTOMER and activate them", async function () {
      await bank
        .connect(owner)
        .updateBankUser(user1.address, UserRole.CUSTOMER, true);

      const data = await bank.connect(owner).getBankUser(user1.address);
      expect(data.role).to.equal(UserRole.CUSTOMER);
      expect(data.isActive).to.equal(true);
    });

    it("Non-admin/non-owner cannot update users", async function () {
      await expect(
        bank
          .connect(user1)
          .updateBankUser(user2.address, UserRole.CUSTOMER, true)
      ).to.be.revertedWith(
        "Only administrators or the owner can execute this."
      );
    });

    it("Owner cannot update themself", async function () {
      await expect(
        bank
          .connect(owner)
          .updateBankUser(owner.address, UserRole.CUSTOMER, true)
      ).to.be.revertedWith("Cannot update yourself");
    });

    it("Admin cannot set roles higher than CUSTOMER", async function () {
      // Owner makes admin an ADMIN and active
      await bank
        .connect(owner)
        .updateBankUser(admin.address, UserRole.ADMIN, true);

      // Admin tries to give user1 ADMIN role
      await expect(
        bank
          .connect(admin)
          .updateBankUser(user1.address, UserRole.ADMIN, true)
      ).to.be.revertedWith(
        "Administrators cannot update roles higher than CUSTOMER"
      );
    });

    it("Only owner can update an OWNER user", async function () {
      // Owner makes user2 an OWNER
      await bank
        .connect(owner)
        .updateBankUser(user2.address, UserRole.OWNER, true);

      // Owner makes admin ADMIN
      await bank
        .connect(owner)
        .updateBankUser(admin.address, UserRole.ADMIN, true);

      // Admin attempts to downgrade owner user2 -> CUSTOMER
      await expect(
        bank
          .connect(admin)
          .updateBankUser(user2.address, UserRole.CUSTOMER, true)
      ).to.be.revertedWith("Only an owner can update an owner");
    });

    it("Non-admin/non-owner cannot call getBankUser", async function () {
      await expect(
        bank.connect(stranger).getBankUser(owner.address)
      ).to.be.revertedWith(
        "Only administrators or the owner can execute this."
      );
    });
  });

  // ---------------------------------------------------------------------------
  describe("📊 Interest Rate Management", function () {
    it("Owner can change interest rate for new deposits", async function () {
      await expect(
        bank.connect(owner).changeNewDepositInterestPercentage(250)
      )
        .to.emit(bank, "BankInterestPercentageUpdated")
        .withArgs(250);
    });

    it("Admin can also change interest rate", async function () {
      await bank
        .connect(owner)
        .updateBankUser(admin.address, UserRole.ADMIN, true);

      await expect(
        bank.connect(admin).changeNewDepositInterestPercentage(300)
      )
        .to.emit(bank, "BankInterestPercentageUpdated")
        .withArgs(300);
    });

    it("Non-admin/non-owner cannot change interest rate", async function () {
      await expect(
        bank.connect(user1).changeNewDepositInterestPercentage(123)
      ).to.be.revertedWith(
        "Only administrators or the owner can execute this."
      );
    });
  });

  // ---------------------------------------------------------------------------
  describe("💰 Deposit & Withdrawal (single deposit per user)", function () {
    beforeEach(async function () {
      await bank.connect(owner).setBankStatus(true);
      // Make user1 a CUSTOMER and active
      await bank
        .connect(owner)
        .updateBankUser(user1.address, UserRole.CUSTOMER, true);
    });

    it("Authorized, active customer can deposit", async function () {
      const amount = toWei(1);

      await expect(
        bank.connect(user1).depositEtherClient({ value: amount })
      )
        .to.emit(bank, "BankUserMakeDeposit")
        .withArgs(user1.address, amount);
    });

    it("Non-customer (role NONE) cannot deposit", async function () {
      // user2 has default role NONE & inactive
      await expect(
        bank.connect(user2).depositEtherClient({ value: toWei(1) })
      ).to.be.revertedWith("Only customers can execute this.");
    });

    it("Inactive user cannot deposit", async function () {
      // Set user2 as CUSTOMER but inactive
      await bank
        .connect(owner)
        .updateBankUser(user2.address, UserRole.CUSTOMER, false);

      await expect(
        bank.connect(user2).depositEtherClient({ value: toWei(1) })
      ).to.be.revertedWith("Only active users can execute this.");
    });

    it("Cannot deposit when bank is inactive", async function () {
      await bank.connect(owner).setBankStatus(false);

      await expect(
        bank.connect(user1).depositEtherClient({ value: toWei(1) })
      ).to.be.revertedWith("Bank is inactive.");
    });

    it("Cannot deposit zero amount", async function () {
      await expect(
        bank.connect(user1).depositEtherClient({ value: 0 })
      ).to.be.revertedWith("Please send some ETH.");
    });

    it("User cannot deposit twice", async function () {
      await bank.connect(user1).depositEtherClient({ value: toWei(1) });

      await expect(
        bank.connect(user1).depositEtherClient({ value: toWei(1) })
      ).to.be.revertedWith("You have already deposited.");
    });

    it("Cannot withdraw before maturity (2 minutes)", async function () {
      await bank.connect(user1).depositEtherClient({ value: toWei(1) });

      await expect(
        bank.connect(user1).withdraw()
      ).to.be.revertedWith("You deposit has not reached maturity yet.");
    });

    it("Withdraw pays principal + interest with default rate (100 BPS/min, /100)", async function () {
      // Top up bank so it can pay interest
      await bank.connect(owner).depositEtherOwner({ value: toWei(10) });

      // User deposit 1 ETH
      await bank.connect(user1).depositEtherClient({ value: toWei(1) });

      // Wait 5 minutes
      await time.increase(5 * 60);

      // Expected interest: 5 * principal = 5 ETH
      const expectedTotal = toWei(6n); // BigInt

      const balanceBefore = await ethers.provider.getBalance(user1.address);

      // Perform withdrawal
      const tx = await bank.connect(user1).withdraw();
      const receipt = await tx.wait();

      // ✔ FIX: use tx.gasPrice
      const gasCost = receipt.gasUsed * tx.gasPrice;

      const balanceAfter = await ethers.provider.getBalance(user1.address);

      // All BigInts
      const received = balanceAfter - balanceBefore + gasCost;

      expect(received).to.equal(expectedTotal);
    });

    it("Withdraw fails if bank cannot pay interest", async function () {
      // Only user's 1 ETH is in the contract
      await bank.connect(user1).depositEtherClient({ value: toWei(1) });

      await time.increase(3 * 60); // 3 minutes -> total = 4 ETH required

      await expect(
        bank.connect(user1).withdraw()
      ).to.be.revertedWith("Bank cannot payout interest, contact owner");
    });
  });

  // ---------------------------------------------------------------------------
  describe("🔍 View Functions", function () {
    it("Should return correct contract ETH balance", async function () {
      // Owner sends some ETH via depositEtherOwner
      await bank
        .connect(owner)
        .depositEtherOwner({ value: toWei(3) });

      const balance = await bank.getEthBalance();
      expect(balance).to.equal(toWei(3));
    });
  });

  // ---------------------------------------------------------------------------
  describe("🛡️ Security", function () {
    it("Rejects direct ETH transfers (receive)", async function () {
      await expect(
        owner.sendTransaction({
          to: await bank.getAddress(),
          value: toWei(1),
        })
      ).to.be.revertedWith("Direct deposits are not supported");
    });
  });
});
