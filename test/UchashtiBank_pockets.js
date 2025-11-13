const { expect } = require("chai");
const { ethers } = require("hardhat");
const { time } = require("@nomicfoundation/hardhat-network-helpers");

const PocketTransactionType = {
  DEPOSIT: 0,
  WITHDRAWAL: 1
};

describe("🏦 UchashtiBank - Family/Group Pocket Feature", function () {
  let Bank, bank, owner, admin, alice, bob, charlie;

  beforeEach(async function () {
    [owner, admin, alice, bob, charlie] = await ethers.getSigners();

    Bank = await ethers.getContractFactory("UchashtiBank");
    bank = await Bank.deploy();
    await bank.waitForDeployment();

    // Owner activates the bank
    await bank.setBankStatus(true);

    // Owner promotes admin and activates users
    await bank.updateBankUser(admin.address, 2, true); // ADMIN = 2
    await bank.updateBankUser(alice.address, 1, true); // CUSTOMER = 1
    await bank.updateBankUser(bob.address, 1, true);
    await bank.updateBankUser(charlie.address, 1, true);
  });

  describe("🧱 Pocket Creation & Management", function () {
    it("Should allow active customer to create a pocket", async function () {
      await bank.connect(alice).createPocket();
      const count = await bank.getPockets(alice.address);
      expect(count).to.equal(1n);
    });

    it("Should prevent non-active user from creating a pocket", async function () {
      await bank.updateBankUser(bob.address, 1, false); // deactivate
      await expect(bank.connect(bob).createPocket()).to.be.revertedWith(
        "Only active users can execute this."
      );
    });
  });

  describe("💰 Pocket Deposits", function () {
    beforeEach(async function () {
      await bank.connect(alice).createPocket();
    });

    it("Should allow pocket owner to deposit ETH", async function () {
      await bank.connect(alice).depositPocket(alice.address, 0, {
        value: ethers.parseEther("1"),
      });

      const balance = await bank
        .connect(alice)
        .getPocketBalance(alice.address, 0);
      expect(balance).to.equal(ethers.parseEther("1"));
    });

    it("Should reject zero deposit", async function () {
      await expect(
        bank.connect(alice).depositPocket(alice.address, 0, { value: 0 })
      ).to.be.revertedWith("Please send some ETH.");
    });

    it("Should prevent unauthorized users from depositing", async function () {
      await expect(
        bank.connect(bob).depositPocket(alice.address, 0, {
          value: ethers.parseEther("1"),
        })
      ).to.be.revertedWith("Only pocket users can execute this function");
    });
  });

  describe("👥 Pocket User Management", function () {
    beforeEach(async function () {
      await bank.connect(alice).createPocket();
    });

    it("Should allow pocket owner to assign user with withdraw permission", async function () {
      await bank
        .connect(alice)
        .updatePocketUser(
          alice.address,
          0,
          bob.address,
          1, // USER
          true
        );

      await bank.connect(bob).depositPocket(alice.address, 0, {
        value: ethers.parseEther("1"),
      });

      const balance = await bank
        .connect(alice)
        .getPocketBalance(alice.address, 0);

      expect(balance).to.equal(ethers.parseEther("1"));
    });

    it("Should allow owner to promote admin in pocket", async function () {
      await bank
        .connect(alice)
        .updatePocketUser(alice.address, 0, bob.address, 2, true);
    });

    it("Should prevent user from making themselves admin", async function () {
      await expect(
        bank
          .connect(bob)
          .updatePocketUser(alice.address, 0, bob.address, 2, true)
      ).to.be.revertedWith(
        "Only pocket owner or admins can execute this function"
      );
    });
  });

  describe("💸 Pocket Withdrawals", function () {
    beforeEach(async function () {
      await bank.connect(alice).createPocket();
      await bank
        .connect(alice)
        .updatePocketUser(alice.address, 0, bob.address, 1, true); // authorize bob
      await bank.connect(alice).depositPocket(alice.address, 0, {
        value: ethers.parseEther("2"),
      });
    });

    it("Should allow authorized user to withdraw with permission", async function () {
      const balanceBefore = await ethers.provider.getBalance(bob.address);
      await time.increase(2 * 60);

      await bank
        .connect(bob)
        .withdrawPocket(alice.address, 0, ethers.parseEther("1"));

      const balanceAfter = await ethers.provider.getBalance(bob.address);
      expect(balanceAfter).to.be.gt(balanceBefore);
    });

    it("Should reject withdrawal without permission", async function () {
      await bank
        .connect(alice)
        .updatePocketUser(alice.address, 0, charlie.address, 1, false);

      await expect(
        bank
          .connect(charlie)
          .withdrawPocket(alice.address, 0, ethers.parseEther("1"))
      ).to.be.revertedWith(
        "You do not have permission to withdraw from this pocket"
      );
    });

    it("Should reject withdrawal exceeding balance", async function () {
      await expect(
        bank
          .connect(alice)
          .withdrawPocket(alice.address, 0, ethers.parseEther("5"))
      ).to.be.revertedWith("Insufficient pocket balance");
    });
  });

  describe("📜 Pocket Transactions and Interest", function () {
    beforeEach(async function () {
      await bank.connect(alice).createPocket();
      await bank.connect(alice).depositPocket(alice.address, 0, {
        value: ethers.parseEther("1"),
      });
    });

    it("Should store transaction history", async function () {
      const txCount = await bank
        .connect(alice)
        .getPocketTransactions(alice.address, 0);

      expect(txCount).to.equal(1n);
    });

    it("Should calculate some interest over time", async function () {
      await time.increase(10 * 60);

      await bank
        .connect(alice)
        .withdrawPocket(alice.address, 0, ethers.parseEther("0.5"));
    });

    it("Should create new transaction after withdraw", async function () {
      await bank
        .connect(alice)
        .withdrawPocket(alice.address, 0, ethers.parseEther("0.5"));

      const txCount = await bank
        .connect(alice)
        .getPocketTransactions(alice.address, 0);

      expect(txCount).to.equal(2n);

      const tx = await bank
        .connect(alice)
        .getPocketTransactionById(alice.address, 0, 1);

      expect(tx.transactionType).to.equal(PocketTransactionType.WITHDRAWAL);
    });

    it("Should have correct amount left after withdrawal", async function () {
      await bank
        .connect(alice)
        .withdrawPocket(alice.address, 0, ethers.parseEther("0.5"));
        
      const tx = await bank
        .connect(alice)
        .getPocketTransactionById(alice.address, 0, 0);

      expect(tx.amountLeft).to.equal(ethers.parseEther("0.5"));
    });
  });
});
